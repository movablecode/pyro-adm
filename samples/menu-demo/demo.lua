-- samples/menu-demo/demo.lua — Generic radial pie menu sample data (zero game-specific values).
-- Can be loaded and verified headlessly without any game pack.

return {
  id = "menu-demo",
  title = "Sample Target",
  screen_w = 1280,
  screen_h = 720,
  open_at = { x = 640, y = 360 },
  -- Style-independent action list: each item has a stable `id`, display `label`, and optional `children`.
  items = {
    { id = "look", label = "Look" },
    { id = "use",  label = "Use" },
    { id = "talk", label = "Talk" },
    { id = "inspect_detail", label = "Inspect Detail" },
    {
      id = "extra_group",
      label = "Extra Actions",
      children = {
        { id = "extra_push", label = "Push" },
        { id = "extra_pull", label = "Pull" },
      },
    },
    { id = "take", label = "Take" },
  },
}
