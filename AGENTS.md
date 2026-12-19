# Planet Colony Survivor

- Simulation runs in a hidden 2D `Logic` layer; visuals render in 3D. Keep pixel-to-metre conversion in `scripts/world/space.gd`.
- GDScript (Godot 4.8): use explicit types for values read from untyped Dictionaries (`:=` cannot infer them). Use typed vars, params, returns, and signals.
- Keep sprite-sheet layout changes synced across `Items`, `World`, `ColonistSprite`, `resource_sprite.gdshader`, `hud.gd`, and sheet-size tests.
- Run `python tools/lint_repo.py` for style, `.uid`/`.import`, header, and doc hygiene checks.
