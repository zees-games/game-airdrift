<p align="right"><a href="README.md">← Back to docs</a></p>

# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_native_route.gd`

- One seeded lobby is ridden all script, native, and native under `route_verify`; positions and velocities must match every tick. A map's first ride on a machine plans its route from a fresh bake and fresh annotations; every later one reads them from the nav cache (`user://g2g_nav`), and the two routes differ (same length, other points). So each map is ridden once first, unrecorded, to leave the cache warm: the three recorded rides then plan the same way on a cold or a warm machine.
