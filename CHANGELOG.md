# Changelog

## 0.1.0

- Initial Foundation modules: math, tags, zones, fields, zones and fields, modifiers, and conditions.
- Modifier evaluation includes every live modifier.
- Zone occupancy events use the caller-provided event allocator.
- Added one usage example per module, plus windowed Zones and Fields examples.
- Added Reservations: exclusive or shared capacity, expiry, cancel, owner identity, and generational handles.
- Added `reservations.Table.remove` so an unused resource can be dropped.
- Added `modifiers.Value.isValid` so a caller can check whether a modifier handle is still live.
