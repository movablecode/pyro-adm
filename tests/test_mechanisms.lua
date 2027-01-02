-- tests/test_mechanisms.lua — Headless unit/integration tests with neutral sample data
-- Covers:
--   1. world state (persistent characters + door-to-door travel)
--   2. character-bound interaction (menu/look/talk/stand follow character)
--   3. walk-around (standing actor footprint + depth offset + polygon edge fallback)
--   4. wallpaper idle rotation (in-place tiered idle pools + one_shot return)
--   5. modal play hover without outlines (no hotspot rect outlines, glow/dim/cursor, debug key)
--   6. theme (resolve/mix/with_alpha/set_theme propagation)
--   7. intro card (wide/full, phases, skip, preview without flag mutation, neutral hint)
--   8. narration (configurable speakers, pagination, UTF-8 typewriter, no auto-advance)
--   9. expression cut (trigger, slide_in/hold/slide_out, draw fail-open, skip)
--  10. dock (neutral English defaults, custom labels override, fan animation, modals/confirm)

return function(adm, test, assert_eq, _assert_near)
  local world = adm.modules.world
  local actions = adm.modules.actions
  local autonomy_mod = adm.modules.autonomy
  local theme_mod = adm.modules.theme
  local presentation_mod = adm.modules.presentation
  local modal_play_mod = adm.modules.modal_play
  local save_mod = adm.modules.save

  local function make_rect_room(id, exits, spawns, opts)
    opts = opts or {}
    return {
      id = id,
      width = opts.width or 1280,
      height = opts.height or 720,
      walk_area = opts.walk_area or {
        { 100, 420 }, { 1180, 420 }, { 1180, 680 }, { 100, 680 },
      },
      walk_around = opts.walk_around,
      obstacles = opts.obstacles or {},
      scale = opts.scale or { near_y = 680, far_y = 420, near_s = 1.0, far_s = 0.6 },
      spawns = spawns or {},
      exits = exits or {},
      data = opts.data,
    }
  end

  local function make_mock_gfx()
    local calls = { fill = {}, rect = {}, line = {}, text = {}, fill_circle = {}, sprite = {} }
    local g = {
      fill = function(x, y, w, h, c)
        calls.fill[#calls.fill + 1] = { x = x, y = y, w = w, h = h, c = c }
      end,
      rect = function(x, y, w, h, c)
        calls.rect[#calls.rect + 1] = { x = x, y = y, w = w, h = h, c = c }
      end,
      line = function(x1, y1, x2, y2, c)
        calls.line[#calls.line + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2, c = c }
      end,
      fill_circle = function(x, y, r, c)
        calls.fill_circle[#calls.fill_circle + 1] = { x = x, y = y, r = r, c = c }
      end,
      sprite = function(sp, x, y, opts)
        calls.sprite[#calls.sprite + 1] = { sp = sp, x = x, y = y, opts = opts }
      end,
      text = function(x, y, s, c, opts)
        calls.text[#calls.text + 1] = { x = x, y = y, s = s, c = c, opts = opts }
      end,
      text_width = function(s, opts)
        local sc = (opts and opts.scale) or 1
        return #tostring(s or "") * 8 * sc
      end,
      blend = function() end,
    }
    return g, calls
  end

  local function make_two_room_inst(extra_opts)
    local opts = extra_opts or {}
    local inst = adm.new({
      debug_output_title = "Debug Output: mech",
      show_debug = false,
      theme = opts.theme,
      character_interact = opts.character_interact,
      dock = opts.dock,
      intro_card_opts = opts.intro_card,
    })
    inst:load_data({
      pack = {
        start_room = "hall",
        player_id = "hero",
      },
      actors = {
        hero = { id = "hero", name = "Hero", speed = 260, autonomy = "player" },
        clerk = {
          id = "clerk",
          name = "Clerk",
          speed = 240,
          autonomy = "wallpaper",
          menu = {
            { label = "Look", action = "look" },
            { label = "Talk", action = "talk" },
          },
          look_lines = { "A quiet clerk holding a ledger." },
          talk = {
            start = { who = "clerk", text = { "Welcome to the hall." } },
            after_end = { who = "clerk", text = { "The evening shift is calm." } },
          },
          talk_by_room = {
            courtyard = {
              start = { who = "clerk", text = { "Fresh air out in the courtyard." } },
            },
          },
          default_talk = "Need something?",
          talk_stand_offset = 100,
          after_end_flag = "chapter_done",
        },
        guest = {
          id = "guest",
          name = "Guest",
          speed = 200,
          autonomy = "wallpaper",
          motions = {
            idle_plain_1 = { path = "plain1.png", w = 90, h = 160, anchor_x = 0.5, anchor_y = 1.0, fps = 4, frames = 1, loop = true },
            idle_plain_2 = { path = "plain2.png", w = 90, h = 160, anchor_x = 0.5, anchor_y = 1.0, fps = 4, frames = 1, loop = true },
            idle_bored_1 = { path = "bored1.png", w = 90, h = 160, anchor_x = 0.5, anchor_y = 1.0, fps = 4, frames = 1, loop = true },
            idle_very_1  = { path = "very1.png",  w = 90, h = 160, anchor_x = 0.5, anchor_y = 1.0, fps = 4, frames = 1, loop = false },
            idle_sig_1   = { path = "sig1.png",   w = 90, h = 160, anchor_x = 0.5, anchor_y = 1.0, fps = 4, frames = 1, loop = false },
          },
          autonomy_opts = {
            plain_min_s = 3.0,
            plain_max_s = 5.0,
            idle_pools = {
              plain = { front = { "idle_plain_1", "idle_plain_2" }, back = { "idle_plain_1" } },
              bored = { front = { "idle_bored_1" }, back = { "idle_bored_1" } },
              very_bored = { front = { "idle_very_1" }, back = { "idle_very_1" } },
              signature = { front = { "idle_sig_1" }, back = { "idle_sig_1" } },
            },
            idle_tiers = {
              { name = "signature", after = 75, gap = 100 },
              { name = "very_bored", after = 40, gap = 50 },
              { name = "bored", after = 15, gap = 20 },
            },
          },
        },
        stranger = { id = "stranger", name = "Stranger", autonomy = "wallpaper" },
      },
      rooms = {
        make_rect_room("hall", {
          { id = "door_east", to = "courtyard", x = 1120, y = 520, target_x = 180, target_y = 520 },
        }, {
          { id = "hero", x = 300, y = 540, dir = "front_right" },
          { id = "clerk", x = 760, y = 540, dir = "front_left" },
        }, {
          data = { interact = { npcs = { { id = "clerk", name = "Clerk" } }, talk = {} } },
        }),
        make_rect_room("courtyard", {
          { id = "door_west", to = "hall", x = 180, y = 520, target_x = 1060, target_y = 520 },
        }, {
          { id = "guest", x = 880, y = 560, dir = "front_left" },
        }, {
          data = { interact = { npcs = {}, talk = {} } },
        }),
      },
    })
    return inst
  end

  -- 1. World state (persistent characters + door-to-door travel)
  test("world state: persistent characters & door-to-door travel", function()
    local inst = make_two_room_inst()
    assert_eq(inst.world_state:get("hero").room, "hall")
    assert_eq(inst.world_state:get("clerk").room, "hall")
    assert_eq(inst.world_state:get("guest").room, "courtyard")
    assert(inst.actors.clerk ~= nil, "clerk must start in hall")
    assert(inst.actors.guest == nil, "guest must not start in hall")

    -- Move clerk immediately to courtyard (door entry -> walk inward)
    local ok, err = inst:move_character("clerk", {
      to_room = "courtyard",
      walk_to = { 560, 560 },
      face = "front_right",
      travel_time = 0,
      immediate = true,
    })
    assert(ok, "move_character failed: " .. tostring(err))
    assert_eq(inst.world_state:get("clerk").room, "courtyard")
    assert(inst.actors.clerk == nil, "clerk must disappear from hall after moving")

    -- Visit courtyard, advance until arrival walk finishes
    inst:start_room("courtyard")
    assert(inst.actors.clerk ~= nil, "clerk must appear in courtyard")
    for _ = 1, 240 do inst.world_state:update(1 / 60, inst); inst:update(1 / 60, false) end
    local cx, cy = inst.actors.clerk.x, inst.actors.clerk.y
    assert(math.abs(cx - 560) < 25 and math.abs(cy - 560) < 25, "clerk must settle near walk_to destination")

    -- Round-trip back to hall and courtyard: no duplicate, position persists
    inst:start_room("hall")
    assert(inst.actors.clerk == nil, "clerk must not respawn in hall")
    inst:start_room("courtyard")
    assert(inst.actors.clerk ~= nil, "clerk must remain in courtyard")
    assert(math.abs(inst.actors.clerk.x - cx) < 2, "clerk x must persist across room changes")

    -- Save/restore preserves world_state; reset restores initial spawns
    local snap = save_mod.snapshot(inst)
    assert(snap.world_state ~= nil, "snapshot must include world_state")
    inst:reset_world_state()
    assert_eq(inst.world_state:get("clerk").room, "hall")
    save_mod.restore(inst, snap)
    assert_eq(inst.world_state:get("clerk").room, "courtyard")
  end)

  -- 2. Character-bound interaction
  test("character interact: menu/look/talk/stand follow character", function()
    local inst = make_two_room_inst({
      character_interact = {
        default_menu = {
          { label = "Inspect", action = "look" },
          { label = "Greet", action = "talk" },
        },
        default_look_text = "You see {name}.",
        default_talk_text = "{name} nods politely.",
      },
    })
    -- Move clerk into courtyard (which has empty interact.npcs and talk)
    inst:move_character("clerk", {
      to_room = "courtyard",
      walk_to = { 620, 560 },
      travel_time = 0,
      immediate = true,
    })
    inst:start_room("courtyard")
    for _ = 1, 240 do inst:update(1 / 60, false) end

    local menu, src = inst:get_character_menu("clerk")
    assert(type(menu) == "table" and #menu == 2, "clerk menu must follow to courtyard (" .. tostring(src) .. ")")
    local look = inst:get_character_look_lines("clerk")
    assert_eq(look[1], "A quiet clerk holding a ledger.")
    local node, nid = inst:resolve_character_talk("clerk", "start")
    assert(node and node.text[1] == "Fresh air out in the courtyard.", "room talk must resolve for courtyard: " .. tostring(nid))

    -- After-end redirect via configured after_end_flag
    inst.flags.chapter_done = true
    local post_node, post_id = inst:resolve_character_talk("clerk", "start")
    assert_eq(post_id, "after_end")
    assert_eq(post_node.text[1], "The evening shift is calm.")

    -- Stand position tracks current actor location
    local sx, sy = inst:get_character_talk_stand(inst.actors.clerk, inst:player())
    assert(sx and sy and math.abs(sx - inst.actors.clerk.x) <= 120, "talk_stand must follow current position")

    -- Unconfigured character gets default menu & talk (never mute/unclickable)
    local sm, ssrc = inst:get_character_menu("stranger")
    assert(sm and #sm == 2 and ssrc == "default_menu")
    local st, _, st_src = inst:resolve_character_talk("stranger", "start")
    assert(st and st_src == "global_default_talk" and st.text[1] == "Stranger nods politely.")
  end)

  -- 3. Walk-around
  test("walk-around: standing footprint, depth offset & edge fallback", function()
    assert_eq(world.DEFAULT_FOOTPRINT_RX, 125)
    assert_eq(world.DEFAULT_FOOTPRINT_RY, 48)

    local room = make_rect_room("open", {}, {}, {
      walk_around = { footprint_rx = 125, footprint_ry = 48, prefer_depth = true, depth_bias = 0.65 },
      scale = { near_y = 680, far_y = 420, near_s = 1.0, far_s = 1.0 },
    })
    local walker = { id = "hero", x = 350, y = 550, state = "walk", speed = 260 }
    local blocker = { id = "clerk", x = 640, y = 550, state = "idle", visible = true }
    local fps = world.collect_actor_footprints({ hero = walker, clerk = blocker }, walker, room)
    assert(fps and #fps == 1, "blocker footprint must be collected")
    local path, found = world.find_path(350, 550, 930, 550, room, 20, fps)
    assert(found and #path > 1, "A* must route around standing actor")
    local max_dy = 0
    for _, p in ipairs(path) do
      local dy = math.abs(p.y - 550)
      if dy > max_dy then max_dy = dy end
    end
    assert(max_dy >= 30, "expected depth detour around standing actor, got max_dy=" .. tostring(max_dy))

    -- Back-wall blocked: blocker near top edge, route must pass in front (+y)
    local edge_blocker = { id = "clerk", x = 640, y = 435, state = "idle", visible = true }
    local efps = world.collect_actor_footprints({ hero = walker, clerk = edge_blocker }, walker, room)
    local epath, efound = world.find_path(350, 445, 930, 445, room, 20, efps)
    assert(efound, "edge-blocked detour must succeed")
    local went_front = false
    for _, p in ipairs(epath) do
      if p.y > 470 then went_front = true end
    end
    assert(went_front, "must route around open front side when back wall blocks")

    -- plan_walk integrates footprints cleanly
    local plan, walked = actions.plan_walk(walker, 930, 550, room, "front_right", { hero = walker, clerk = blocker })
    assert(type(plan) == "table" and (walked or #plan >= 0), "plan_walk must return a valid walk plan")
  end)

  -- 4. Wallpaper idle rotation
  test("wallpaper idle rotation: stays in place & cycles tiers", function()
    local inst = make_two_room_inst()
    inst:start_room("courtyard")
    local guest = inst.actors.guest
    assert(guest ~= nil, "guest must exist in courtyard")
    local x0, y0 = guest.x, guest.y

    local mgr = autonomy_mod.new(inst, { rng = function() return 0.1 end })
    mgr:reset_room(inst.room)
    local seen_tiers = {}
    for _ = 1, 140 * 10 do -- 140s at 0.1s steps
      mgr:update(0.1)
      if guest.queue then guest.queue:update(0.1, inst) end
      if guest.override_clip then
        for tier, pool in pairs(guest.autonomy_opts.idle_pools) do
          for _, list in pairs(pool) do
            for _, cid in ipairs(list) do
              if cid == guest.override_clip then seen_tiers[tier] = true end
            end
          end
        end
      end
      assert_eq(guest.x, x0, "wallpaper NPC must never move horizontally")
      assert_eq(guest.y, y0, "wallpaper NPC must never move vertically")
    end
    assert(seen_tiers.plain, "plain tier clip must play")
    assert(seen_tiers.bored, "bored tier clip must play")
    assert(seen_tiers.very_bored, "very_bored tier clip must play")
  end)

  -- 5. Modal play hover without outlines
  test("modal play: hover uses dim/glow/cursor without hotspot rect outlines", function()
    local mp = modal_play_mod.new()
    local g, calls = make_mock_gfx()
    local cursor_seen = "default"
    local orig_game = pyro and pyro.game
    if not pyro then pyro = {} end
    pyro.game = {
      set_cursor = function(c) cursor_seen = c end,
    }
    local inst = make_two_room_inst()
    inst.modal_play = mp
    local sp_handle = { id = "dummy_sprite" }
    local load_img = function() return sp_handle, 120, 80 end

    mp:register({
      closeup = {
        id = "closeup",
        panel_size = { w = 1000, h = 600 },
        hotspots = {
          {
            id = "token",
            rect = { x = 200, y = 200, w = 120, h = 80 },
            label = "Token",
            visual = { kind = "sprite", sprite = "token.png" },
          },
          {
            id = "spot",
            rect = { x = 500, y = 200, w = 100, h = 100 },
            label = "Spot",
            visual = { kind = "none" },
          },
        },
      },
    })
    assert(mp:open("closeup", inst), "modal must open")

    -- Idle draw: no hotspot rect outlines
    calls.rect, calls.fill, calls.fill_circle, calls.sprite = {}, {}, {}, {}
    mp:draw(g, 1280, 720, inst, load_img)
    local panel_x, panel_y = (1280 - 1000) / 2, (720 - 600) / 2
    for _, rc in ipairs(calls.rect) do
      local is_hs = (rc.x == panel_x + 200 and rc.y == panel_y + 200) or (rc.x == panel_x + 500 and rc.y == panel_y + 200)
      assert(not is_hs, "idle must not draw hotspot rect outline")
    end

    -- Hover over sprite hotspot
    mp:on_mouse_move(panel_x + 260, panel_y + 240, true, inst)
    inst:update_hover_cursor()
    assert_eq(cursor_seen, "pointer")
    calls.rect, calls.fill, calls.fill_circle, calls.sprite = {}, {}, {}, {}
    mp:draw(g, 1280, 720, inst, load_img)
    for _, rc in ipairs(calls.rect) do
      local is_hs = (rc.x == panel_x + 200 and rc.y == panel_y + 200)
      assert(not is_hs, "hover must not draw hotspot rect outline")
    end
    assert(#calls.fill_circle == 0, "nothing round may be drawn over the object")
  local strips = 0
  for _, f in ipairs(calls.fill) do if (f.h or 99) <= 14 and (f.h or 0) > 0 then strips = strips + 1 end end
  assert(strips >= 3, "hover must draw a thin focus light below the object")
    local has_dim = false
    for _, fl in ipairs(calls.fill) do
      if type(fl.c) == "string" and fl.c:sub(1, 7):upper() == "#000000" then
        has_dim = true
        break
      end
    end
    assert(not has_dim, "hover must not dim a box-shaped cut-out around the item")
    local brightened = false
    for _, sp in ipairs(calls.sprite) do
      if sp.opts and tonumber(sp.opts.gain) and sp.opts.gain > 1.0 then
        brightened = true
        break
      end
    end
    assert(brightened, "hovered sprite hotspot must brighten with gain > 1.0")

    -- Debug key H toggles debug hit outlines
    mp:on_key("h", 0, true, inst)
    assert_eq(mp.show_debug_hits, true)
    calls.rect = {}
    mp:draw(g, 1280, 720, inst, load_img)
    local found_dbg_rect = false
    for _, rc in ipairs(calls.rect) do
      if rc.x == panel_x + 200 and rc.y == panel_y + 200 then
        found_dbg_rect = true
        break
      end
    end
    assert(found_dbg_rect, "debug toggle H must draw hotspot hit rect")

    -- Moving outside clears cursor back to default
    mp:on_mouse_move(panel_x + 10, panel_y + 10, true, inst)
    inst:update_hover_cursor()
    assert_eq(cursor_seen, "default")
    pyro.game = orig_game
  end)

  -- 6. Theme
  test("theme: neutral defaults, helpers & set_theme propagation", function()
    local def = theme_mod.resolve(nil)
    assert_eq(def.primary, theme_mod.DEFAULT.primary)
    assert_eq(def.text, "#FFFFFF")
    assert_eq(theme_mod.with_alpha("#102030", 0.5), "#10203080")
    assert_eq(theme_mod.base_hex("#abcdef88"), "#ABCDEF")

    local inst = adm.new({ debug_output_title = "Debug Output: theme", show_debug = false })
    inst.menu = adm.modules.menu.new({ screen_w = 1280, screen_h = 720 })
    inst.dock = adm.modules.dock.new({})
    local th = inst:set_theme({ primary = "#336699", secondary = "#CCEEFF", panel = "#10141C" })
    assert_eq(th.primary, "#336699")
    assert_eq(inst.menu.theme.border, "#336699")
    local g = make_mock_gfx()
    inst.dock:draw(g, 1280, 720, nil, inst)
    assert_eq(inst.dock.border_color, "#336699")
    assert_eq(inst.dock.hover_border, "#CCEEFF")
  end)

  -- 7. Intro card
  test("intro card: wide & full styles, skip, preview without flag mutation", function()
    local inst = make_two_room_inst({
      intro_card = { style = "wide" },
    })
    inst:load_data({
      characters = {
        { id = "clerk", name = "Clerk", big_name = "CLERK", subtitle = "Hall Staff", line = "Orderly and calm." },
      },
    })
    local g, calls = make_mock_gfx()
    local done_called = false
    local started = inst.intro_card:try_trigger(inst, "clerk", function() done_called = true end)
    assert(started, "first trigger must open intro card")
    assert(inst.intro_card:is_met(inst, "clerk"), "met flag must be set on trigger")

    -- Advance past lead-in and draw: neutral skip hint must appear
    inst.intro_card:update(0.6)
    inst.intro_card:draw(g, 1280, 720, inst, function() return nil end)
    local found_hint = false
    for _, t in ipairs(calls.text) do
      if t.s == "[Space / Click] Skip" then found_hint = true; break end
    end
    assert(found_hint, "default skip hint must be neutral English")

    -- Skip closes card and invokes callback
    inst.intro_card:on_key("space", 0, true, inst)
    assert_eq(inst.intro_card:is_active(), false)
    assert_eq(done_called, true)

    -- Preview re-opens card with full style without altering flags
    local flags_before = inst.flags.met_clerk
    assert(inst.intro_card:preview(inst, "clerk"), "preview must open met card")
    inst.intro_card.style = "full"
    inst.intro_card:update(0.6)
    calls.text = {}
    inst.intro_card:draw(g, 1280, 720, inst, function() return nil end)
    assert_eq(inst.flags.met_clerk, flags_before, "preview must not alter met flags")
    inst.intro_card:skip()
  end)

  -- 8. Narration
  test("narration: configurable speakers, pagination & no auto-advance", function()
    assert_eq(presentation_mod.is_narration("narration"), true)
    assert_eq(presentation_mod.is_narration("narrator_custom"), false)
    presentation_mod.set_narration_speakers({ "narration", "narrator_custom" })
    assert_eq(presentation_mod.is_narration("narrator_custom"), true)
    presentation_mod.set_narration_speakers({ "narration" })

    local inst = make_two_room_inst()
    local long_text = string.rep("The wind moves softly across the quiet courtyard stones. ", 12)
    inst.dialog:say("narration", long_text, { max_lines = 3, width = 760 })
    local cl = inst.dialog.current_line
    assert(cl and cl.is_narration == true, "narration line must be flagged is_narration")
    assert_eq(cl.timeout, nil, "narration must never auto-advance")
    assert(cl.narration and #cl.narration.pages >= 2, "long narration must paginate across multiple pages")

    local g, calls = make_mock_gfx()
    local layout = presentation_mod.draw_narration(g, 1280, 720, {
      pages = cl.narration.pages,
      page_index = 1,
      revealed_chars = 12,
      width = 760,
    }, {})
    assert(layout and layout.revealed_chars == 12, "draw_narration must respect revealed_chars")
    assert(#calls.text > 0, "draw_narration must draw text")
  end)

  -- 9. Expression cut
  test("expression cut: trigger, animate phases, draw fail-open & close", function()
    local inst = make_two_room_inst()
    local ec = inst.expression_cut
    ec:register({
      surprised = { id = "surprised", who = "clerk", image = "cut_surprised.png", label = "!" },
    })
    assert(ec:trigger(inst, "surprised"), "expression cut must trigger")
    assert_eq(ec:is_active(), true)
    local g = make_mock_gfx()
    ec:update(0.25)
    ec:draw(g, 1280, 720, inst, function() return nil end) -- fail-open when image missing
    ec:update(2.5)
    assert_eq(ec:is_active(), false, "expression cut must close automatically after hold+exit")
    assert(#ec.history >= 1, "expression cut must record history")
  end)

  -- 10. Dock
  test("dock: neutral default labels, custom override, fan & modals", function()
    local d = adm.modules.dock.new({ slot_count = 3 })
    assert_eq(d.labels.save, "Save")
    assert_eq(d.labels.settings, "Settings")
    assert_eq(d.labels.toggle, "Menu")
    assert_eq(d.entries[1].label, "Save")

    -- Fan-out animation progresses over update(dt)
    d.fan_open = true
    assert_eq(d:entry_progress(1), 0)
    d:update(0.25)
    assert(d:entry_progress(1) > 0.5, "fan entry must slide out during animation")

    -- Custom labels override works
    local d2 = adm.modules.dock.new({ labels = { save = "Store", toggle = "Options" } })
    assert_eq(d2.entries[1].label, "Store")
    assert_eq(d2.labels.toggle, "Options")

    -- Confirm prompt uses default/custom yes/no
    local confirmed = false
    d:ask_confirm("Test?", function() confirmed = true end)
    assert_eq(d.confirm.yes_label, "Yes")
    assert_eq(d.confirm.no_label, "No")
    d.confirm.on_yes()
    assert_eq(confirmed, true)

    -- Settings modal opens and consumes draw cleanly
    local inst = make_two_room_inst()
    inst.dock = d
    local g, calls = make_mock_gfx()
    d:open_modal("settings", inst)
    assert_eq(d:is_modal_open(), true)
    d:draw_modals(g, 1280, 720, nil, inst)
    assert(#calls.text > 0, "settings modal must draw labels")
  end)

  test("actions.act: mirrors left-only clip when actor faces right, honors allow_flip=false & explicit flip_x", function()
    local inst = make_two_room_inst()
    local clerk = inst.actors.clerk
    clerk.motions.read_note = { frames = 12, fps = 12, loop = false, allow_flip = true }
    clerk.motions.fixed_sign = { frames = 12, fps = 12, loop = false, allow_flip = false }
    clerk.motions.wave_front_right = { frames = 12, fps = 12, loop = false, allow_flip = true }

    -- Left-facing: unflipped
    clerk:set_state("idle", "front_left")
    local a1 = actions.act(clerk, "read_note", { blocking = false })
    assert_eq(a1:start(inst), "running")
    assert_eq(clerk.active_flip_x, false)
    a1:finish(inst, "done")

    -- Right-facing + allow_flip=true: mirrored
    clerk:set_state("idle", "front_right")
    local a2 = actions.act(clerk, "read_note", { blocking = false })
    assert_eq(a2:start(inst), "running")
    assert_eq(clerk.active_flip_x, true)
    a2:finish(inst, "done")
    assert_eq(clerk.dir, "front_right")

    -- Right-facing + allow_flip=false: NOT mirrored, warns
    local warned = 0
    local orig_warn = inst.dbg.warn
    inst.dbg.warn = function(self, msg)
      warned = warned + 1
      if orig_warn then orig_warn(self, msg) end
    end
    local a3 = actions.act(clerk, "fixed_sign", { blocking = false })
    assert_eq(a3:start(inst), "running")
    assert_eq(clerk.active_flip_x, false)
    assert(warned >= 1, "expected warning for allow_flip=false on right-facing actor")
    a3:finish(inst, "done")

    -- Right-facing + explicit opts.flip_x=false: honored
    local a4 = actions.act(clerk, "read_note", { blocking = false, flip_x = false })
    assert_eq(a4:start(inst), "running")
    assert_eq(clerk.active_flip_x, false)
    a4:finish(inst, "done")

    -- Right-side directional clip name: not double-flipped
    local a5 = actions.act(clerk, "wave_front_right", { blocking = false })
    assert_eq(a5:start(inst), "running")
    assert_eq(clerk.active_flip_x, false)
    a5:finish(inst, "done")
  end)

  test("modal_play: right click opens pie menu (declared & default 2 items), blocks modal underneath, keeps Esc/X/outside close", function()
    local inst = make_two_room_inst()
    inst.menu = adm.modules.menu.new()
    inst.menu.inst = inst
    local sounds = {}
    inst.modal_play = adm.modules.modal_play.new({
      sound = {
        available = function() return true end,
        load = function() return true end,
        play = function(id) sounds[#sounds + 1] = id; return true end,
      },
      default_look_label = "Inspect",
      default_action_label = "Activate",
      default_look_text = "A plain detail.",
    })
    inst.modal_play.inst = inst
    inst.modal_play:register({
      id = "desk_closeup",
      panel_size = { w = 800, h = 500 },
      hotspots = {
        {
          id = "bell",
          rect = { x = 100, y = 100, w = 120, h = 100 },
          label = "Bell",
          actions = { { type = "sound", id = "bell_ding" } },
        },
        {
          id = "drawer",
          rect = { x = 300, y = 100, w = 120, h = 100 },
          label = "Drawer",
          menu = {
            { label = "Examine", action = "look", text = "Dusty oak." },
            { label = "Pull", action = "primary" },
            { label = "Hidden", action = "say", text = "nope", requires = { flags = { "never_set" } } },
          },
          actions = { { type = "set_flag", flag = "drawer_pulled", value = true } },
        },
      },
    })

    inst:open_modal("desk_closeup")
    local lay = inst.modal_play:layout(1280, 720)
    local bx = lay.panel.x + 160
    local by = lay.panel.y + 150
    local dx = lay.panel.x + 360
    local dy = lay.panel.y + 150

    -- RMB on empty panel space and outside panel do nothing (never close modal)
    local _, r_empty = inst.modal_play:on_mouse(lay.panel.x + 20, lay.panel.y + 20, "right", true, inst)
    assert_eq(r_empty, "modal_play_right_noop")
    assert_eq(inst.modal_play:is_open(), true)
    assert_eq(inst.menu:is_open(), false)
    local _, r_out = inst.modal_play:on_mouse(5, 5, "right", true, inst)
    assert_eq(r_out, "modal_play_right_noop")
    assert_eq(inst.modal_play:is_open(), true)

    -- RMB on hotspot without menu -> default 2 items; primary runs exact left-click action once
    local ok_b, r_b = inst.modal_play:on_mouse(bx, by, "right", true, inst)
    assert_eq(ok_b, true)
    assert_eq(r_b, "modal_menu_open:bell")
    assert_eq(inst.menu:is_open(), true)
    assert_eq(#inst.menu.radial_items, 2)
    assert_eq(inst.menu.radial_items[1].label, "Inspect")
    assert_eq(inst.menu.radial_items[2].label, "Activate")

    -- While menu is open, modal receives nothing
    assert_eq(inst.modal_play:on_mouse(lay.close.x + 5, lay.close.y + 5, "left", true, inst), false)
    assert_eq(inst.modal_play:on_mouse_move(bx, by, true, inst), false)
    assert_eq(inst.modal_play:on_key("escape", nil, true, inst), false)

    -- Esc closes menu first, leaving modal open
    inst.menu:on_key("escape", nil, true)
    assert_eq(inst.menu:is_open(), false)
    assert_eq(inst.modal_play:is_open(), true)

    -- Reopen & select primary action (slot 2) -> plays bell_ding exactly once
    inst.modal_play:on_mouse(bx, by, "right", true, inst)
    local s2 = inst.menu:relayout().radial.slots[2]
    inst.menu:on_mouse(s2.x + 5, s2.y + 5, "left", true)
    assert_eq(#sounds, 1)
    assert_eq(sounds[1], "bell_ding")

    -- Declared menu filters by requires
    inst.modal_play:on_mouse(dx, dy, "right", true, inst)
    assert_eq(#inst.menu.radial_items, 2)
    assert_eq(inst.menu.radial_items[1].label, "Examine")
    assert_eq(inst.menu.radial_items[2].label, "Pull")

    -- Direct close cleans up open menu
    inst:close_modal("test")
    assert_eq(inst.menu:is_open(), false)
    assert_eq(inst.modal_play:is_open(), false)
  end)

  test("game_settings: defaults, validation warnings, broken JSON fallback, and hot reload apply", function()
    local gs = adm.modules.game_settings
    local defaults = gs.defaults()
    assert_eq(defaults.walk.fast_factor_default, 1.6)
    assert_eq(defaults.dialog.min_line_duration_s, 1.5)
    assert_eq(defaults.doors.fade_out_s, 0.25)

    -- Missing file returns defaults silently
    local warns = {}
    local s_miss, vw_miss, exists = gs.load_file("__missing_game_settings__.json", function(m) warns[#warns + 1] = m end)
    assert_eq(exists, false)
    assert_eq(#vw_miss, 0)
    assert_eq(#warns, 0)
    assert_eq(s_miss.walk.double_click_px, 12)

    -- Invalid types, unknown keys, out-of-range values warn and fall back
    local vwarns
    local s_bad
    s_bad, vwarns = gs.load_text('{"_help":"ok","unknown_grp":{},"walk":{"bad_key":1,"fast_factor":"nope","double_click_s":99},"npc":{"roam_min_s":60,"roam_max_s":10}}')
    assert(#vwarns >= 5, "expected validation warnings")
    assert_eq(s_bad.walk.fast_factor_default, 1.6)
    assert_eq(s_bad.walk.double_click_s, 0.35)
    assert_eq(s_bad.npc.roam_min_s, 28)
    assert_eq(s_bad.npc.roam_max_s, 52)

    -- Broken JSON warns and falls back
    local s_broken, bwarns, ok_parse = gs.load_text("{broken json")
    assert_eq(ok_parse, false)
    assert(#bwarns >= 1, "expected broken JSON warning")
    assert_eq(s_broken.walk.fast_factor_default, 1.6)

    -- Apply updates live instance & diff flags restart-required keys
    local inst = adm.new({ debug_output = false })
    inst.menu = adm.modules.menu.new()
    local prev = gs.defaults()
    local next_s = gs.defaults()
    next_s.ui.menu_radius_px = 90
    next_s.doors.open_start_frame = 22
    gs.apply(inst, next_s, adm.modules)
    assert_eq(inst.menu.radius, 90)
    local changed, restart = gs.diff(prev, next_s)
    assert_eq(#changed, 2)
    assert_eq(#restart, 1)
    assert_eq(restart[1], "doors.open_start_frame")
    gs.apply(nil, prev, adm.modules)
  end)
end
