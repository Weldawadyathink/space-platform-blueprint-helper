local geometry = require("geometry")

local CHUNK_SIZE = 32
local PADDING_TILES = CHUNK_SIZE
local MAX_CHUNKS_PER_PLACEMENT = 1024
local MAX_BOOK_DEPTH = 16

local prototype_dimensions = {}

local function pos_x(position)
  return position.x or position[1]
end

local function pos_y(position)
  return position.y or position[2]
end

local function is_valid_record(record)
  return record ~= nil and record.valid
end

local function is_synchronized_record(record)
  local ok, is_preview = pcall(function()
    return record.is_preview
  end)

  return ok and not is_preview
end

local function resolve_record(record, player)
  for _ = 1, MAX_BOOK_DEPTH do
    if not is_valid_record(record) then
      return nil
    end

    if record.type == "blueprint" then
      if is_synchronized_record(record) then
        return record
      end

      return nil
    end

    if record.type ~= "blueprint-book" then
      return nil
    end

    local ok, selected_record = pcall(function()
      return record.get_selected_record(player)
    end)
    if not ok then
      return nil
    end

    record = selected_record
  end

  return nil
end

local function is_readable_stack(stack)
  return stack ~= nil and stack.valid and stack.valid_for_read
end

local function resolve_stack(stack)
  for _ = 1, MAX_BOOK_DEPTH do
    if not is_readable_stack(stack) then
      return nil
    end

    if stack.is_blueprint then
      return stack
    end

    if not stack.is_blueprint_book then
      return nil
    end

    local active_index = stack.active_index
    if active_index == nil then
      return nil
    end

    local inventory = stack.get_inventory(defines.inventory.item_main)
    if inventory == nil or not inventory.valid then
      return nil
    end

    if active_index < 1 or active_index > #inventory then
      return nil
    end

    stack = inventory[active_index]
  end

  return nil
end

local function resolve_cursor_blueprint(player)
  local record = resolve_record(player.cursor_record, player)
  if record ~= nil then
    return record
  end

  return resolve_stack(player.cursor_stack)
end

local function read_blueprint(blueprint)
  local ok_entities, entities = pcall(function()
    return blueprint.get_blueprint_entities()
  end)
  if not ok_entities then
    return nil, nil
  end

  local ok_tiles, tiles = pcall(function()
    return blueprint.get_blueprint_tiles()
  end)
  if not ok_tiles then
    return nil, nil
  end

  if (entities == nil or next(entities) == nil) and (tiles == nil or next(tiles) == nil) then
    return nil, nil
  end

  return entities, tiles
end

local function get_snap_to_grid(blueprint)
  local ok, snap_to_grid = pcall(function()
    return blueprint.blueprint_snap_to_grid
  end)

  if ok then
    return snap_to_grid
  end

  return nil
end

local function include_bounds(bounds, left_top_x, left_top_y, right_bottom_x, right_bottom_y)
  if bounds.min_x == nil then
    bounds.min_x = left_top_x
    bounds.min_y = left_top_y
    bounds.max_x = right_bottom_x
    bounds.max_y = right_bottom_y
    return
  end

  bounds.min_x = math.min(bounds.min_x, left_top_x)
  bounds.min_y = math.min(bounds.min_y, left_top_y)
  bounds.max_x = math.max(bounds.max_x, right_bottom_x)
  bounds.max_y = math.max(bounds.max_y, right_bottom_y)
end

local function get_entity_dimensions(name)
  local dimensions = prototype_dimensions[name]
  if dimensions ~= nil then
    return dimensions.width, dimensions.height
  end

  local prototype = prototypes.entity[name]
  if prototype == nil then
    dimensions = { width = 1, height = 1 }
  else
    dimensions = {
      width = prototype.tile_width or 1,
      height = prototype.tile_height or 1
    }
  end

  prototype_dimensions[name] = dimensions
  return dimensions.width, dimensions.height
end

local function direction_radians(direction)
  return ((direction or defines.direction.north) / 16) * (math.pi * 2)
end

local function rotated_dimensions(width, height, direction)
  if direction == nil or direction == defines.direction.north or direction == defines.direction.south then
    return width, height
  end

  if direction == defines.direction.east or direction == defines.direction.west then
    return height, width
  end

  local angle = direction_radians(direction)
  local cos = math.abs(math.cos(angle))
  local sin = math.abs(math.sin(angle))

  return width * cos + height * sin, width * sin + height * cos
end

local function compute_local_bounds(entities, tiles)
  local bounds = {}
  local local_hub

  if tiles ~= nil then
    for _, tile in pairs(tiles) do
      local x = pos_x(tile.position)
      local y = pos_y(tile.position)
      if x ~= nil and y ~= nil then
        include_bounds(bounds, x, y, x + 1, y + 1)
      end
    end
  end

  if entities ~= nil then
    for _, entity in pairs(entities) do
      local x = pos_x(entity.position)
      local y = pos_y(entity.position)
      if x ~= nil and y ~= nil then
        if entity.name == "space-platform-hub" and local_hub == nil then
          local_hub = { x = x, y = y }
        end

        local width, height = get_entity_dimensions(entity.name)
        width, height = rotated_dimensions(width, height, entity.direction)
        include_bounds(bounds, x - width / 2, y - height / 2, x + width / 2, y + height / 2)
      end
    end
  end

  if bounds.min_x == nil then
    return nil, nil
  end

  return bounds, local_hub
end

local function get_padding(snap_to_grid, direction)
  local pad_x = PADDING_TILES
  local pad_y = PADDING_TILES

  if snap_to_grid ~= nil then
    local grid_x = math.abs(pos_x(snap_to_grid) or 0)
    local grid_y = math.abs(pos_y(snap_to_grid) or 0)

    grid_x, grid_y = rotated_dimensions(grid_x, grid_y, direction)

    pad_x = pad_x + grid_x
    pad_y = pad_y + grid_y
  end

  return { x = pad_x, y = pad_y }
end

local function get_platform_hub_position(surface)
  local platform = surface.platform
  if platform == nil then
    return nil
  end

  local hub = platform.hub
  if hub == nil or not hub.valid then
    return nil
  end

  return hub.position
end

local function generate_and_chart_chunks(surface, force, player, range)
  if range == nil then
    return
  end

  local width = range.max_x - range.min_x + 1
  local height = range.max_y - range.min_y + 1
  if width < 1 or height < 1 then
    return
  end

  local missing_chunks, overflow = geometry.collect_missing_chunks(
    range,
    function(chunk)
      return surface.is_chunk_generated(chunk)
    end,
    MAX_CHUNKS_PER_PLACEMENT
  )

  -- Collect first so an excessive placement never queues a partial set of requests.
  if overflow then
    player.print(
      "Space Platform Blueprint Helper: skipped helper generation for more than "
        .. MAX_CHUNKS_PER_PLACEMENT
        .. " missing chunks; limit is "
        .. MAX_CHUNKS_PER_PLACEMENT
        .. "."
    )
    return
  end

  for _, chunk in pairs(missing_chunks) do
    surface.request_to_generate_chunks(
      { x = chunk.x * CHUNK_SIZE + CHUNK_SIZE / 2, y = chunk.y * CHUNK_SIZE + CHUNK_SIZE / 2 },
      0
    )
  end

  if #missing_chunks > 0 then
    surface.force_generate_chunk_requests()
  end

  force.chart(surface, {
    { x = range.min_x * CHUNK_SIZE, y = range.min_y * CHUNK_SIZE },
    { x = (range.max_x + 1) * CHUNK_SIZE, y = (range.max_y + 1) * CHUNK_SIZE }
  })
end

local function on_pre_build(event)
  if event.flip_horizontal == nil and event.flip_vertical == nil then
    return
  end

  local player = game.get_player(event.player_index)
  if player == nil then
    return
  end

  local surface = player.surface
  if surface.platform == nil then
    return
  end

  if not player.is_cursor_blueprint() then
    return
  end

  local blueprint = resolve_cursor_blueprint(player)
  if blueprint == nil then
    return
  end

  local entities, tiles = read_blueprint(blueprint)
  local local_bounds, local_hub = compute_local_bounds(entities, tiles)
  if local_bounds == nil then
    return
  end

  local world_bounds = geometry.estimate_world_bounds(
    local_bounds,
    {
      position = event.position,
      direction = event.direction,
      flip_horizontal = event.flip_horizontal,
      flip_vertical = event.flip_vertical,
      local_hub = local_hub,
      world_hub = get_platform_hub_position(surface)
    },
    get_padding(get_snap_to_grid(blueprint), event.direction)
  )
  generate_and_chart_chunks(surface, player.force, player, geometry.chunk_range(world_bounds))
end

script.on_event(defines.events.on_pre_build, on_pre_build)
