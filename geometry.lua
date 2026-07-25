local geometry = {}

local CHUNK_SIZE = 32

local function pos_x(position)
  return position.x or position[1]
end

local function pos_y(position)
  return position.y or position[2]
end

local function is_finite(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
end

local function has_finite_position(position)
  return position ~= nil
    and is_finite(pos_x(position))
    and is_finite(pos_y(position))
end

local function include_point(bounds, x, y)
  if bounds.min_x == nil then
    bounds.min_x = x
    bounds.min_y = y
    bounds.max_x = x
    bounds.max_y = y
    return
  end

  bounds.min_x = math.min(bounds.min_x, x)
  bounds.min_y = math.min(bounds.min_y, y)
  bounds.max_x = math.max(bounds.max_x, x)
  bounds.max_y = math.max(bounds.max_y, y)
end

function geometry.transform_point(x, y, direction, flip_horizontal, flip_vertical)
  if flip_horizontal then
    x = -x
  end

  if flip_vertical then
    y = -y
  end

  if direction == nil or direction == 0 then
    return x, y
  end

  if direction == 4 then
    return -y, x
  end

  if direction == 8 then
    return -x, -y
  end

  if direction == 12 then
    return y, -x
  end

  local angle = (direction / 16) * (math.pi * 2)
  local cos = math.cos(angle)
  local sin = math.sin(angle)
  return x * cos - y * sin, x * sin + y * cos
end

function geometry.estimate_world_bounds(local_bounds, placement, padding)
  local center_x = (local_bounds.min_x + local_bounds.max_x) / 2
  local center_y = (local_bounds.min_y + local_bounds.max_y) / 2
  local relative_bounds = {}
  local corners = {
    { x = local_bounds.min_x, y = local_bounds.min_y },
    { x = local_bounds.max_x, y = local_bounds.min_y },
    { x = local_bounds.max_x, y = local_bounds.max_y },
    { x = local_bounds.min_x, y = local_bounds.max_y }
  }

  for _, corner in pairs(corners) do
    local x, y = geometry.transform_point(
      corner.x - center_x,
      corner.y - center_y,
      placement.direction,
      placement.flip_horizontal,
      placement.flip_vertical
    )
    include_point(relative_bounds, x, y)
  end

  local anchor_x = pos_x(placement.position)
  local anchor_y = pos_y(placement.position)

  if has_finite_position(placement.local_hub) and has_finite_position(placement.world_hub) then
    local hub_x, hub_y = geometry.transform_point(
      pos_x(placement.local_hub) - center_x,
      pos_y(placement.local_hub) - center_y,
      placement.direction,
      placement.flip_horizontal,
      placement.flip_vertical
    )
    anchor_x = pos_x(placement.world_hub) - hub_x
    anchor_y = pos_y(placement.world_hub) - hub_y
  end

  local padding_x
  local padding_y
  if type(padding) == "number" then
    padding_x = padding
    padding_y = padding
  else
    padding = padding or {}
    padding_x = pos_x(padding) or 0
    padding_y = pos_y(padding) or 0
  end

  return {
    min_x = anchor_x + relative_bounds.min_x - padding_x,
    min_y = anchor_y + relative_bounds.min_y - padding_y,
    max_x = anchor_x + relative_bounds.max_x + padding_x,
    max_y = anchor_y + relative_bounds.max_y + padding_y
  }
end

function geometry.chunk_range(world_bounds)
  if world_bounds == nil
    or not is_finite(world_bounds.min_x)
    or not is_finite(world_bounds.min_y)
    or not is_finite(world_bounds.max_x)
    or not is_finite(world_bounds.max_y)
  then
    return nil
  end

  return {
    min_x = math.floor(world_bounds.min_x / CHUNK_SIZE),
    min_y = math.floor(world_bounds.min_y / CHUNK_SIZE),
    max_x = math.ceil(world_bounds.max_x / CHUNK_SIZE) - 1,
    max_y = math.ceil(world_bounds.max_y / CHUNK_SIZE) - 1
  }
end

function geometry.collect_missing_chunks(range, is_generated, limit)
  local missing = {}

  for cy = range.min_y, range.max_y do
    for cx = range.min_x, range.max_x do
      local chunk = { x = cx, y = cy }
      if not is_generated(chunk) then
        if #missing == limit then
          return nil, true
        end

        missing[#missing + 1] = chunk
      end
    end
  end

  return missing, false
end

return geometry
