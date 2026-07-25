local geometry = require("geometry")
local geometry_again = require("geometry")

local failures = 0

local function fail(message)
  failures = failures + 1
  io.stderr:write("FAIL: " .. message .. "\n")
end

local function assert_equal(actual, expected, message)
  if actual ~= expected then
    fail(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
  end
end

local function assert_close(actual, expected, message)
  if math.abs(actual - expected) > 1e-9 then
    fail(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
  end
end

local function assert_bounds(actual, expected, message)
  assert_close(actual.min_x, expected.min_x, message .. " min_x")
  assert_close(actual.min_y, expected.min_y, message .. " min_y")
  assert_close(actual.max_x, expected.max_x, message .. " max_x")
  assert_close(actual.max_y, expected.max_y, message .. " max_y")
end

local function assert_range(actual, expected, message)
  assert_equal(actual.min_x, expected.min_x, message .. " min_x")
  assert_equal(actual.min_y, expected.min_y, message .. " min_y")
  assert_equal(actual.max_x, expected.max_x, message .. " max_x")
  assert_equal(actual.max_y, expected.max_y, message .. " max_y")
end

assert_equal(geometry_again, geometry, "geometry require must return the cached module")

local drydock_bounds = { min_x = -159, min_y = -200, max_x = 159, max_y = 600 }
local drydock_expected = {
  [0] = {
    unflipped = { min_x = -191, min_y = -232, max_x = 191, max_y = 632 },
    vertical = { min_x = -191, min_y = -632, max_x = 191, max_y = 232 }
  },
  [4] = {
    unflipped = { min_x = -632, min_y = -191, max_x = 232, max_y = 191 },
    vertical = { min_x = -232, min_y = -191, max_x = 632, max_y = 191 }
  },
  [8] = {
    unflipped = { min_x = -191, min_y = -632, max_x = 191, max_y = 232 },
    vertical = { min_x = -191, min_y = -232, max_x = 191, max_y = 632 }
  },
  [12] = {
    unflipped = { min_x = -232, min_y = -191, max_x = 632, max_y = 191 },
    vertical = { min_x = -632, min_y = -191, max_x = 232, max_y = 191 }
  }
}

for _, direction in ipairs({ 0, 4, 8, 12 }) do
  for _, flip_horizontal in ipairs({ false, true }) do
    for _, flip_vertical in ipairs({ false, true }) do
      local bounds = geometry.estimate_world_bounds(
        drydock_bounds,
        {
          position = { x = 1000, y = 1000 },
          direction = direction,
          flip_horizontal = flip_horizontal,
          flip_vertical = flip_vertical,
          local_hub = { x = 0, y = 0 },
          world_hub = { x = 0, y = 0 }
        },
        32
      )
      local expected = drydock_expected[direction][flip_vertical and "vertical" or "unflipped"]
      assert_bounds(
        bounds,
        expected,
        "Drydock direction=" .. direction
          .. " horizontal=" .. tostring(flip_horizontal)
          .. " vertical=" .. tostring(flip_vertical)
      )
    end
  end
end

local drydock_north = geometry.estimate_world_bounds(
  drydock_bounds,
  {
    position = { x = 500, y = 500 },
    direction = 0,
    local_hub = { x = 0, y = 0 },
    world_hub = { x = 0, y = 0 }
  },
  32
)
assert_bounds(
  drydock_north,
  { min_x = -191, min_y = -232, max_x = 191, max_y = 632 },
  "Drydock north bounds"
)
local drydock_chunks = geometry.chunk_range(drydock_north)
assert_range(
  drydock_chunks,
  { min_x = -6, min_y = -8, max_x = 5, max_y = 19 },
  "Drydock north chunks"
)
assert_equal(drydock_chunks.min_y == -14, false, "Drydock must not use old north chunk minimum")
assert_equal(drydock_chunks.max_y == 13, false, "Drydock must not use old north chunk maximum")

local synthetic_bounds = { min_x = -3, min_y = 2, max_x = 8, max_y = 13 }
local synthetic_local_hub = { x = 2.5, y = 4.25 }
local synthetic_world_hub = { x = 101.75, y = -39.5 }

for _, direction in ipairs({ 0, 4, 8, 12 }) do
  for _, flip_horizontal in ipairs({ false, true }) do
    for _, flip_vertical in ipairs({ false, true }) do
      local placement = {
        position = { x = -900, y = 700 },
        direction = direction,
        flip_horizontal = flip_horizontal,
        flip_vertical = flip_vertical,
        local_hub = synthetic_local_hub,
        world_hub = synthetic_world_hub
      }
      local actual = geometry.estimate_world_bounds(synthetic_bounds, placement, 0)
      local expected = {}
      local corners = {
        { x = synthetic_bounds.min_x, y = synthetic_bounds.min_y },
        { x = synthetic_bounds.max_x, y = synthetic_bounds.min_y },
        { x = synthetic_bounds.max_x, y = synthetic_bounds.max_y },
        { x = synthetic_bounds.min_x, y = synthetic_bounds.max_y }
      }

      for _, corner in ipairs(corners) do
        local x, y = geometry.transform_point(
          corner.x - synthetic_local_hub.x,
          corner.y - synthetic_local_hub.y,
          direction,
          flip_horizontal,
          flip_vertical
        )
        x = x + synthetic_world_hub.x
        y = y + synthetic_world_hub.y
        expected.min_x = expected.min_x and math.min(expected.min_x, x) or x
        expected.min_y = expected.min_y and math.min(expected.min_y, y) or y
        expected.max_x = expected.max_x and math.max(expected.max_x, x) or x
        expected.max_y = expected.max_y and math.max(expected.max_y, y) or y
      end

      assert_bounds(
        actual,
        expected,
        "synthetic hub direction=" .. direction
          .. " horizontal=" .. tostring(flip_horizontal)
          .. " vertical=" .. tostring(flip_vertical)
      )

      local hub_x, hub_y = geometry.transform_point(0, 0, direction, flip_horizontal, flip_vertical)
      assert_close(hub_x + synthetic_world_hub.x, synthetic_world_hub.x, "synthetic mapped hub x")
      assert_close(hub_y + synthetic_world_hub.y, synthetic_world_hub.y, "synthetic mapped hub y")
    end
  end
end

local fractional_anchor = { x = 10.25, y = -7.75 }
local ordinary_bounds = geometry.estimate_world_bounds(
  { min_x = 0, min_y = 0, max_x = 3, max_y = 2 },
  {
    position = fractional_anchor,
    direction = 0,
    local_hub = { x = 1, y = 1 }
  },
  0
)
assert_bounds(
  ordinary_bounds,
  { min_x = 8.75, min_y = -8.75, max_x = 11.75, max_y = -6.75 },
  "ordinary fractional anchor"
)
assert_close((ordinary_bounds.min_x + ordinary_bounds.max_x) / 2, fractional_anchor.x, "ordinary anchor x")
assert_close((ordinary_bounds.min_y + ordinary_bounds.max_y) / 2, fractional_anchor.y, "ordinary anchor y")

local ordinary_matrix_bounds = { min_x = -4, min_y = 1, max_x = 10, max_y = 9 }
local ordinary_fallbacks = {
  { label = "neither hub" },
  { label = "local hub only", local_hub = { x = -100, y = 200 } },
  { label = "world hub only", world_hub = { x = 800, y = -900 } }
}

for _, fallback in ipairs(ordinary_fallbacks) do
  for _, direction in ipairs({ 0, 4, 8, 12 }) do
    for _, flip_horizontal in ipairs({ false, true }) do
      for _, flip_vertical in ipairs({ false, true }) do
        local bounds = geometry.estimate_world_bounds(
          ordinary_matrix_bounds,
          {
            position = fractional_anchor,
            direction = direction,
            flip_horizontal = flip_horizontal,
            flip_vertical = flip_vertical,
            local_hub = fallback.local_hub,
            world_hub = fallback.world_hub
          },
          0
        )
        local half_width = (direction == 4 or direction == 12) and 4 or 7
        local half_height = (direction == 4 or direction == 12) and 7 or 4
        local message = "ordinary " .. fallback.label
          .. " direction=" .. direction
          .. " horizontal=" .. tostring(flip_horizontal)
          .. " vertical=" .. tostring(flip_vertical)

        assert_bounds(
          bounds,
          {
            min_x = fractional_anchor.x - half_width,
            min_y = fractional_anchor.y - half_height,
            max_x = fractional_anchor.x + half_width,
            max_y = fractional_anchor.y + half_height
          },
          message
        )
        assert_close((bounds.min_x + bounds.max_x) / 2, fractional_anchor.x, message .. " anchor x")
        assert_close((bounds.min_y + bounds.max_y) / 2, fractional_anchor.y, message .. " anchor y")
      end
    end
  end
end

assert_range(
  geometry.chunk_range({ min_x = -32, min_y = -64, max_x = 0, max_y = 32 }),
  { min_x = -1, min_y = -2, max_x = -1, max_y = 0 },
  "half-open exact boundaries"
)
assert_range(
  geometry.chunk_range({ min_x = -0.5, min_y = -0.5, max_x = 0, max_y = 0 }),
  { min_x = -1, min_y = -1, max_x = -1, max_y = -1 },
  "half-open negative fractional boundaries"
)
assert_range(
  geometry.chunk_range({ min_x = 0, min_y = 0, max_x = 32, max_y = 32 }),
  { min_x = 0, min_y = 0, max_x = 0, max_y = 0 },
  "half-open positive chunk"
)
assert_equal(
  geometry.chunk_range({ min_x = 0 / 0, min_y = 0, max_x = 32, max_y = 32 }),
  nil,
  "non-finite bounds"
)

local missing_1024, overflow_1024 = geometry.collect_missing_chunks(
  { min_x = 0, min_y = 0, max_x = 31, max_y = 31 },
  function()
    return false
  end,
  1024
)
assert_equal(overflow_1024, false, "1024 missing chunks must not overflow")
assert_equal(#missing_1024, 1024, "1024 missing chunks count")

local missing_1025, overflow_1025 = geometry.collect_missing_chunks(
  { min_x = 0, min_y = 0, max_x = 40, max_y = 24 },
  function()
    return false
  end,
  1024
)
assert_equal(overflow_1025, true, "1025 missing chunks must overflow")
assert_equal(missing_1025, nil, "overflow must not return a partial request list")

local wanted_missing = {
  ["0,0"] = true,
  ["25,25"] = true,
  ["49,49"] = true
}
local sparse_missing, sparse_overflow = geometry.collect_missing_chunks(
  { min_x = 0, min_y = 0, max_x = 49, max_y = 49 },
  function(chunk)
    return not wanted_missing[chunk.x .. "," .. chunk.y]
  end,
  1024
)
assert_equal(sparse_overflow, false, "large generated rectangle must not overflow")
assert_equal(#sparse_missing, 3, "only missing chunks count toward the cap")

if failures > 0 then
  error(tostring(failures) .. " geometry test(s) failed")
end

print("geometry tests passed")
