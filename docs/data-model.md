# Library and sync

## A design

A design is the `.pot.json` format the original app saved, version 2:

```json
{
  "app": "pottery-planner", "version": 2, "units": "fired cm",
  "name": "Mug", "shrink": 12, "wall": 0.55, "floor": 0.7, "fill": 1.0, "density": 1.9, "trim": 10,
  "pts": [{ "x": 3.8, "y": 0, "type": "smooth", "hin": { "dx": 0, "dy": 0 }, "hout": { "dx": 0.2, "dy": 1 } }]
}
```

Lengths are fired cm (`wall` and `floor` too, even though the app shows them in mm), `shrink`
and `trim` are percentages, and `density` is g/cm³. `pts` runs from the base corner up the outer
wall to the rim, with bezier handles as offsets.

`trimPts` is optional: the trim outline, the clay as thrown before trimming, in the same point
format. It starts on the base line outside the base corner and ends on the outer wall. The clay
between it and the wall is the trimmings, so raw clay = clay in the pot + that clay, and the
`trim` percentage is ignored while an outline exists. Designs without one leave the key out.

### Layers (version 3)

A design can hold several pots drawn in the same view, called layers. Each layer is a full pot
with its own profile, walls, clay settings and trim outline, so each has its own capacity,
clay weight and sizes. A version 3 file lists them in `layers`:

```json
{
  "app": "pottery-planner", "version": 3, "units": "fired cm", "name": "Nesting bowls",
  "shrink": 12, "wall": 0.55, "...": "the first layer, repeated here",
  "layers": [
    { "shrink": 12, "wall": 0.55, "floor": 0.7, "fill": 1.0, "density": 1.9, "trim": 60, "pts": [] },
    { "name": "Small", "hidden": true, "shrink": 12, "wall": 0.45, "floor": 0.7, "fill": 1.0, "density": 1.9, "trim": 60, "pts": [] }
  ]
}
```

- A layer's `name` is optional; without one it shows as "Layer 1", "Layer 2" and so on.
  `hidden: true` means it isn't drawn unless it's the selected layer.
- `upsideDown: true` means the layer was thrown upside down: it's drawn turned over within its
  own height, rim on the base line, in the drawing, the library thumbnail and the 3D view. Its
  profile, sizes, capacity and clay are unchanged (the profile is still stored base first).
  A single layer that is upside down is saved as version 3 so the flag is kept.
- `lift` (fired cm, left out at 0) is how far the layer stands above the base line, so a lid can
  sit on its pot. Dragging a layer's base corner up or down sets it. Like `upsideDown` it only
  moves the drawing and the 3D view; the layer's own numbers don't change.
- The first layer is always repeated at the top level, exactly as in version 2, so an older
  app version still opens the design (it sees and edits only the first layer).
- A design with one unnamed, visible layer is saved as version 2 with no `layers` list, so
  existing designs are stored exactly as before until someone adds a layer.
- Reading: a valid `layers` list wins; broken layers in it are dropped; with no usable layers
  the top level is read as a single layer. `shared/fixtures/geometry.json` has example files
  under `files` that both apps must read the same way.

## The database

`supabase/migrations/…_designs.sql` creates one table, `designs`:

| column | meaning |
| --- | --- |
| `id` | uuid, made by the device that created the design |
| `user_id` | owner; row level security lets people see and change only their own |
| `name` | the design's name |
| `data` | the design above, without `name` |
| `updated_at` | when the design was last edited, set by the editing device |
| `deleted_at` | set instead of deleting, so offline devices learn about deletes |
| `server_updated_at` | set by the database on every accepted write |

## Sync

Both apps keep the whole library on the device and work without a connection. A sync:

1. **Push**: upload every design changed on this device (`upsert` by `id`).
2. **Pull**: download rows whose `server_updated_at` is newer than the last pull (minus 5 minutes, to be safe).

Conflicts go to the **newest edit**: the database ignores an upload whose `updated_at` is older
than the stored row's, and a device ignores a download older than its own copy. So if the phone
edits a design offline in the morning and the website edits it in the afternoon, the afternoon
version wins on both once the phone reconnects.

Signing out removes the account's designs from that device. Designs made before signing in
for the first time are added to the account.
