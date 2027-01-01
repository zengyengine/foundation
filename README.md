# foundation

Generic primitives for [Zengy](https://github.com/zengyengine/zengy): tags, zones, fields, modifiers, conditions, and reservations.

The algorithm modules depend only on `std`. Import them from a tool, a dedicated server, or a game without starting a Zengy `App`. Optional plugins live in `foundation_plugin` and target Zengy 0.5.

[Gameplay](https://github.com/zengyengine/gameplay) builds on these primitives. Foundation stays independent of gameplay rules. Smart Objects use Reservations. Attributes use Modifiers.

| Module | Import | Needs | What it gives you |
| --- | --- | --- | --- |
| Math | `@import("math")` | `std` | `Vec2`, `Vec3`, and shared vector helpers |
| Tags | `@import("tags")` | `std` | Hierarchical names, stable ids, include/exclude queries |
| Zones | `@import("zones")` | `math` | Sphere, AABB, capsule, OBB, polygon, custom signed distance |
| Fields | `@import("fields")` | `math` | Scalar and vector sampling, grids, combine operations |
| Zones + Fields | `@import("zones_fields")` | Zones and Fields | Blend a local field into a global field by zone weight |
| Modifiers | `@import("modifiers")` | `std` | Ordered `f32` modifiers with handles and expiry |
| Conditions | `@import("conditions")` | Tags | AND/OR/NOT, tags, numeric compares, diagnostics |
| Reservations | `@import("reservations")` | `std` | Exclusive or shared capacity, expiry, cancel, generational handles |

The facade `@import("zengy_foundation")` re-exports the same modules.

Status: initial version (`0.1.0`). Tested with Zig `0.17.1` and the Zengy revision pinned in `build.zig.zon`. No release tag is published yet; pin the commit you fetch.

## Install

```sh
zig fetch --save=zengy_foundation git+https://github.com/zengyengine/foundation#3883f5566d9a06cc711a75c8caa65dfcd4c51d8d
```

That revision includes Reservations, `Table.remove`, and `modifiers.Value.isValid`. Pin a later commit explicitly when you adopt one. `build.zig.zon` of this package pins Zengy for plugin tests and windowed examples. A consumer that only imports the algorithm modules does not need that SDK dependency.

`build.zig` of your project:

```zig
const foundation = b.dependency("zengy_foundation", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("tags", foundation.module("tags"));
exe.root_module.addImport("zones", foundation.module("zones"));
exe.root_module.addImport("fields", foundation.module("fields"));
exe.root_module.addImport("zengy_foundation", foundation.module("zengy_foundation"));
// optional, requires the package's Zengy dependency to resolve:
exe.root_module.addImport("foundation_plugin", foundation.module("foundation_plugin"));
```

`zones` and `fields` import `math`. `conditions` imports `tags`. `zones_fields` imports both `zones` and `fields`. The named modules already wire those imports. If you compile a source file yourself, add the same imports.

Your project must use the same Zengy SDK revision as the plugin module. The plugin is built against the Zengy dependency declared by this package.

## Quick start

```zig
const tags = @import("tags");
const zones = @import("zones");

var registry = tags.Registry.init(allocator);
defer registry.deinit();
var door = try tags.createSet(allocator, &registry, &.{ "entity.interactive", "state.locked" });
defer door.deinit();

const cave = zones.Zone{
    .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 20 } },
    .blend_distance = 5,
};
const weight = cave.sampleWeight(.{ 8, 0, 0 });
```

Optional Zengy plugins, registered explicitly:

```zig
const foundation_plugin = @import("foundation_plugin");

try app.addPlugin(foundation_plugin.TagsPlugin);          // inserts tags.Registry
try app.addPlugin(foundation_plugin.ZonesPlugin);         // inserts zones.ZoneIndex
try app.addPlugin(foundation_plugin.ReservationsPlugin);  // inserts reservations.Table
```

Plugins are never registered implicitly. After `app.initialize()`, read the resources with `app.resources.get`.

## Math (`math`)

`Vec2` and `Vec3` are `[2]f32` and `[3]f32` in world units, matching Zengy layout.

| Function | Result |
| --- | --- |
| `add2` / `add3`, `sub2` / `sub3`, `scale2` / `scale3` | Component-wise arithmetic |
| `dot2` / `dot3`, `cross3`, `length2` / `length3` | Products and length |
| `normalize3` | Unit vector, or zero when the input is degenerate or non-finite |
| `lerp3` | Linear interpolation without clamping `t` |
| `clamp`, `clamp01` | Finite clamp; non-finite input becomes the lower bound |
| `isFinite2`, `isFinite3` | True when every component is finite |

## Tags (`tags`)

Names are interned once. Hot queries use `TagId`, not strings. Ids are stable for the lifetime of one `Registry`.

| Rule | Behavior |
| --- | --- |
| Alphabet | ASCII letters, digits, and `_`, separated by `.` |
| Length | At most 128 bytes, and at most 32 bytes per segment |
| Ancestors | `intern("environment.outdoor")` also creates `environment` |
| `resolve` | Looks up an existing name and returns `error.UnknownTag` when it is missing |

```zig
var registry = tags.Registry.init(allocator);
defer registry.deinit();

var set = try tags.createSet(allocator, &registry, &.{
    "entity.interactive",
    "surface.wood",
    "state.locked",
});
defer set.deinit();

_ = try registry.intern("state.disabled");
var query = try tags.Query.init(allocator, &registry, .{
    .all = &.{"entity.interactive"},
    .none = &.{"state.disabled"},
    .hierarchical = true,
});
defer query.deinit();

const matched = query.matches(&registry, &set);
const ids = try set.toIds(allocator);          // caller owns the slice
defer allocator.free(ids);
var restored = try tags.Set.fromIds(allocator, &registry, ids);
defer restored.deinit();
```

`Query` requires every name in `all`, at least one name in `any` when that list is non-empty, and none of the names in `none`. With `hierarchical = true`, a stored descendant matches an ancestor query. `containsHierarchical` uses the same rule. `fromIds` rejects ids that the registry does not know.

Errors: `EmptyTag`, `InvalidTag`, `NameTooLong`, `TooManyTags`, `UnknownTag`, `OutOfMemory`.

## Zones (`zones`)

A `Zone` answers where a point sits relative to a shape. Queries are mathematical and do not need a physics provider.

| Shape | Fields |
| --- | --- |
| `sphere` | `center`, `radius` |
| `aabb`, `box` | `min`, `max` with each `min` component `<=` the matching `max` |
| `capsule` | `start`, `end`, `radius` |
| `obb` | `center`, orthonormal `axes`, `half_extents` |
| `polygon2` | borrowed XZ `points`, optional `y_min` / `y_max` |
| `custom` | `context` plus `signedDistanceFn`; negative means inside |

| Method | Meaning |
| --- | --- |
| `signedDistance` | Negative inside, zero on the boundary, positive outside |
| `contains` | True when the zone is enabled and the point is inside or on the shape |
| `distance` | Unsigned distance, zero inside |
| `sampleWeight` | `1` inside, then linear falloff across `blend_distance` |

```zig
const cave = zones.Zone{
    .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 20 } },
    .blend_distance = 5,
    .priority = 10,
};

var index = zones.ZoneIndex.init(allocator);
defer index.deinit();
const handle = try index.add(cave);
const best = index.sampleBest(.{ 0, 1, 0 }); // highest priority, then highest weight

var occupancy = zones.Occupancy.init(allocator);
defer occupancy.deinit();
var events: std.ArrayList(zones.Occupancy.Event) = .empty;
defer events.deinit(allocator);
try occupancy.update(&index, .{ 0, 0, 0 }, &events, allocator);
```

`ZoneIndex` returns generational handles. `get`, `set`, and `remove` reject stale handles. `queryPoint` writes overlapping handles into a caller buffer. `sampleWeights` requires `points.len == out.len`.

`Occupancy.update` appends `enter` and `exit` events. The allocator passed to `update` must own `events`. A point with weight `0` is outside, so the blend fringe counts as inside while the weight stays positive.

Polygon `points` are borrowed for the duration of the query. A polygon with fewer than 3 points is treated as infinitely far away.

## Fields (`fields`)

A field answers which value exists at a position. Fields do not require Zones.

```zig
const temperature = fields.ConstantScalar{ .value = 18 };
const sampled = temperature.sampler().sample(.{ 4, 0, 2 }, 0);

const values = [_]f32{ 0, 10, 20, 30 };
const grid = fields.ScalarGrid{
    .origin = .{ 0, 0 },
    .cell_size = 1,
    .width = 2,
    .height = 2,
    .values = &values, // length must be width * height
};
const grid_sample = grid.sample(.{ 0.5, 0, 0.5 });
const blended = fields.combineScalar(sampled, grid_sample, .lerp, 0.5);
```

| Source | Notes |
| --- | --- |
| `ConstantScalar`, `ConstantVector` | `sampler()` borrows `self` |
| `ScalarGrid` | Bilinear sample on the XZ plane; positions outside the grid clamp to the border |
| `ScalarSampler`, `VectorSampler` | Caller-owned `context` and `sampleFn(context, position, tick)` |
| `hashNoise` | Deterministic value in `[0, 1)` from position, tick, and seed |

`combineScalar` and `combineVector` accept `.add`, `.multiply`, `.min`, `.max`, `.override`, and `.lerp`. The weight is clamped to `[0, 1]`. `.min`, `.max`, and `.override` ignore the weight. `blendScalar` is lerp. `sampleBatch` returns false when the input and output lengths differ.

`Color` is `[4]f32`. This first cut samples scalars and `Vec3` values; it does not include a color field type.

## Zones and Fields (`zones_fields`)

```zig
const inside = zones_fields.blendScalar(
    global.sampler(),
    local.sampler(),
    zone,
    .{ 0, 0, 0 },
    0,
);
```

`blendScalar` and `blendVector` lerp from the global sample toward the local sample using `zone.sampleWeight(position)`. Inside the zone the result is the local sample. Outside the blend distance the result is the global sample.

## Modifiers (`modifiers`)

`Value` owns an ordered list of `f32` modifiers. Evaluation sorts by priority, then by insertion order. Lower priority runs first.

| Operation | Effect |
| --- | --- |
| `.add` | Adds to the current result |
| `.multiply` | Multiplies the current result |
| `.override` | Replaces the current result |
| `.clamp` | Clamps the current result to `min`..`max` |
| `.min`, `.max` | Limits the current result |
| `.percentage` | Adds `value * base`, using the original base |

```zig
var speed = modifiers.Value.init(allocator, 10);
defer speed.deinit();
_ = try speed.add(.{ .operation = .{ .add = 2 }, .priority = 0 });
_ = try speed.add(.{ .operation = .{ .multiply = 1.5 }, .priority = 1 });
const boosted = try speed.evaluate(); // 18

const freeze = try speed.add(.{
    .operation = .{ .override = 0 },
    .priority = 5,
    .duration_ticks = 2,
});
speed.tick(2);                 // drops the expired override
_ = speed.remove(freeze);      // false: the handle is already stale
```

`evaluate` returns `error{OutOfMemory}!f32` and reuses a cache until the next mutation. `setBase` replaces the unmodified base. `isValid` reports whether a modifier handle is still live. `removeSource` drops every modifier with that `source`. `duration_ticks = null` means permanent. `modifiers.apply` applies a caller-ordered slice and does not sort.

## Conditions (`conditions`)

Conditions are side-effect free. Child slices and pointers are borrowed for the evaluation.

```zig
const children = [_]conditions.Condition{
    conditions.hasTag(interactive),
    conditions.missingTag(disabled),
    conditions.compare("distance", .lt, 3),
};
const rule = conditions.all(&children);
const context = conditions.Context{
    .tags = &set,
    .registry = &registry,
    .properties = &properties,
};
const passed = conditions.evaluate(rule, &context);
const diagnosis = conditions.evaluateDiagnose(conditions.compare("distance", .gt, 10), &context);
```

| Node | Behavior |
| --- | --- |
| `all`, `any`, `not` | Boolean composition. An empty `any` fails. |
| `has_tag`, `missing_tag` | Exact membership in `context.tags`. A missing set fails `has_tag`. |
| `compare` | Reads `context.properties`. A missing map or name fails. |
| `custom` | Calls a predicate that must not mutate observable state |
| `constant` | Literal true or false |

`evaluateDiagnose` records the first failing leaf. Comparisons are `eq`, `ne`, `lt`, `le`, `gt`, and `ge`. `Context.registry` and `Context.user` are available to custom predicates; the built-in tag nodes use the resolved `TagId` and `context.tags`.

## Reservations (`reservations`)

A `Table` reserves exclusive or shared capacity on caller-defined resources. Capacity `1` is exclusive. A larger capacity is shared.

```zig
var reservations = reservations.Table.init(allocator);
defer reservations.deinit();
try reservations.define(resource_id, 1);

const reservation = try reservations.acquire(.{
    .resource = resource_id,
    .owner = entity_id,
    .duration_ticks = 300,
});
defer _ = reservations.release(reservation);
```

| Rule | Behavior |
| --- | --- |
| `define` | Declares capacity. Capacity `0` is rejected. A resource with live claims cannot be redefined. |
| `remove` | Drops an unused resource. Live claims return `error.Occupied`. An unknown resource returns `error.UnknownResource`. |
| `acquire` | Claims `units` (default 1). The same owner cannot hold two live claims on one resource. |
| `release` / `cancel` | Frees capacity and invalidates the handle. Stale handles return false. |
| `cancelOwner` | Releases every live claim of that owner. |
| `tick` | Decrements timed claims and invalidates handles that reach zero. `duration_ticks = null` never expires. |
| `acquireBatch` | Resolves conflicts by lower owner id, then original request order. Rejected requests write `null`. |

`isValid`, `claim`, `remaining`, and `capacity` read the current table. Handles are generational: a released slot reused later does not revive an old handle.

## Examples

Headless examples print one line and exit:

```sh
zig build run-example-tags
zig build run-example-zones
zig build run-example-fields
zig build run-example-zones-fields
zig build run-example-modifiers
zig build run-example-conditions
zig build run-example-reservations
zig build run-examples
```

Windowed examples need SDL3, the desktop Zengy profile, and wgpu-native:

```sh
# from a Zengy checkout
python3 tools/wgpu/install_wgpu.py --output .deps/wgpu-native

zig build run-example-zones-visual -Dwgpu-root=/absolute/path/to/.deps/wgpu-native -Dwith-zengy=true
zig build run-example-fields-visual -Dwgpu-root=/absolute/path/to/.deps/wgpu-native -Dwith-zengy=true
zig build run-examples-visual -Dwgpu-root=/absolute/path/to/.deps/wgpu-native -Dwith-zengy=true
```

When this repository sits next to a Zengy checkout at `../../..`, the default `wgpu-root` points at that checkout's `.deps/wgpu-native`. Pass `-Dwgpu-root` otherwise. Escape or the close button ends the window. `ZENGY_EXAMPLE_FRAMES=12` exits after 12 frames.

| Example | What it shows |
| --- | --- |
| Zones | A sphere and an AABB with blend falloff. Move the mouse to sample both weights. |
| Fields | A scalar heatmap. The mouse reads the interpolated grid value. |

Tags, Modifiers, Conditions, and Reservations stay headless because they are data and queries.

## Tests

```sh
zig build test --summary all
zig build test-plugin -Dwith-zengy=true
zig build test-consumer
```

`zig build test` runs the unit tests, the headless examples, and the Zones-only consumer. The Zengy plugin and visual examples are opt-in with `-Dwith-zengy=true`; plain module imports and headless tests do not resolve the SDK. The algorithm modules do not need a window or a GPU.

## Limits and notes

- Tag ids belong to one registry. Do not reuse an id from another registry.
- Zone queries do not replace physics collision.
- Fields in this cut are scalar, `Vec3`, grids, and caller samplers. Color fields and `Vec2` fields are not included.
- Modifier operations are the fixed set above. Custom operations are not included.
- ECS tag storage is not included. Attach your own component and query it with this module.
- Reservations identify resources and owners with caller-chosen integers. They do not move entities or run navigation.
- Licensed under the MIT License (see `LICENSE`).
