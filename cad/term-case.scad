// term desk case: Raspberry Pi 4B on the official RPi 7" Touch Display (1st gen)
//
// Two printed parts, PETG:
//   tub   — open-front shell the display drops into, held by 4 x M3 into the
//           display's steel tabs. Prints back face down.
//   stand — holds the tub tilted back 45°, glass bottom edge 60 mm above the
//           desk. Prints base down, no supports.
// Only a USB-C power cord leaves the case. M3 screws go straight into printed
// holes (no inserts).
//
// Render (bash; stable nixpkgs `openscad` is 2021.01, use openscad-unstable):
//   SCAD="nix run nixpkgs#openscad-unstable -- --backend=manifold --hardwarnings"
//   $SCAD -D 'PART="tub_print"'   -o /tmp/term-tub.stl   cad/term-case.scad
//   $SCAD -D 'PART="stand_print"' -o /tmp/term-stand.stl cad/term-case.scad
//   $SCAD -D 'PART="collide"'     -o /tmp/collide.stl    cad/term-case.scad
//     -> must fail with "Current top level object is empty." (no collision)
//
// Hardware:
//   8 x M3x12 socket-head screws, one size for both jobs:
//     4 into the display tabs (no washers), driven from the back with a
//       2.5 mm hex key reaching >= 35 mm (the counterbores are ~31 deep)
//     4 through the stand plate into the tub, with M3 washers
//   4 x 10 mm stick-on rubber feet (optional)
//
// Coordinates (tub space, used everywhere): look at the BACK of the display
// with the ribbon/flex edge at the bottom.
//   X right, 0 at the lens left edge as seen from the back
//   Y up,    0 at the lens bottom (flex) edge
//   Z depth, 0 at the glass front face, + toward the back
// Seen from the front X is mirrored: back-view x = 68.69 is 68.69 mm from the
// front-view right edge.

// ── Selector ──────────────────────────────────────────────
// "assembly" | "tub_print" | "stand_print" | "collide" | "ref"
PART = "assembly";
$fn  = 64;

// ── Display + Pi measurements ─────────────────────────────
LENS_W        = 192.96;  // RPL product brief RP-008247; official drawings 2015 rev 006 & V3 rev 003
LENS_H        = 110.76;  // same sources
LENS_R        = 6.5;     // glass corner radius, truetex
GLASS_T       = 1.1;     // 0.7 per V3 drawing; some units 1.1 (RPL white paper RP-003473): model the thick case
MODULE_BACK_Z = 5.96;    // V3 side view
TAB_Z         = 8.46;    // = 5.96 + 2.5, V3 side view (truetex gives 8.40)
FRAME         = [11.89, 3.53, 166.2, 100.6];  // x0, y0, w, h: both official drawings
M3_HOLES      = [[32.54, 23.53], [158.74, 23.53],
                 [32.54, 89.18], [158.74, 89.18]];  // both official drawings (12.54+20.0, +126.2; 3.53+20.0, +65.65)
TAB_SIZE      = [15, 8];  // steel tab block around each M3 hole, scaled from V3 back view
M3_MAX_PEN    = 2.9;     // truetex: max screw penetration into the tab
M3_MIN_PEN    = 1.7;     // truetex: tab thread depth
PI_ORIGIN     = [57.49, 30.83];  // board SD edge, USB-C edge: official M2.5 holes [60.99, 34.33] minus 3.5 inset
PI_W          = 85;      // RPL Pi 4 drawing
PI_H          = 56;      // RPL Pi 4 drawing
PCB_T         = 1.6;     // RPL Pi 4 drawing (upper bound; RPL doesn't publish it)
PI_Z          = 20.0;    // Pi underside: RPL/Distrelec fact sheet "194 x 110 x 20 incl. standoffs"
MAX_STACK_Z   = 44.0;    // user measured term face-down: table to highest point (jumpers/heatsinks/USB)
USBC_X        = PI_ORIGIN.x + 11.2;      // 68.69, RPL Pi 4 drawing
USBC_Z        = PI_Z + PCB_T + 1.6;      // 23.2, RPL Pi 4 drawing (receptacle 3.2 tall)
PLUG_W        = 12;      // user's cable (USB-C spec max 12.85)
PLUG_H        = 7;       // user's cable (USB-C spec max 7.0)
FLEX_X        = [45, 120];  // V3 front-view flex tail ~76.8-144.2 from front-left, mirrored, ±3

// ── Design parameters ─────────────────────────────────────
// Lens-to-skirt clearance. Position is set by the screws, not the skirt;
// the bottom is larger for the flex wrapping round the glass edge.
GAP_SIDE      = 0.6;
GAP_TOP       = 0.6;
GAP_BOTTOM    = 2.0;
WALL          = 2.4;
SKIRT_FRONT_Z = 0.3;     // skirt front edge sits behind the glass front face; no front lip anywhere

INNER_BACK_Z  = MAX_STACK_Z + 3;         // 47
BACK_T        = 2.4;
OUTER_BACK_Z  = INNER_BACK_Z + BACK_T;   // 49.4

SCREW_L       = 12;      // M3x12: the one screw for display tabs and stand
POST_D        = 10;
PAD_T         = SCREW_L - (M3_MIN_PEN + M3_MAX_PEN) / 2;  // 9.7: screw goes 2.3 into the tab
M3_CLEAR      = 3.4;
CBORE_D       = 6.5;

M3_PILOT      = 2.9;     // self-tap into PETG (machinistcalcs FDM chart)
STAND_BOSS_D  = 8;
STAND_BOSS_L  = 10;
PILOT_DEPTH   = BACK_T + STAND_BOSS_L - 1;   // 11.4, blind with a 1 mm floor
STAND_WASHER_T = 0.5;    // M3 washer under the stand screw head
STAND_MIN_ENGAGE = 6;    // minimum thread into the tub for the stand screws
STAND_BOSS_XY = [[20, 30], [LENS_W - 20, 30], [20, 80], [LENS_W - 20, 80]];

USB_SLOT      = [14.5, 10];  // X x Z, corner r 1, centred on USBC_X / USBC_Z

VENT_W        = 2.5;     // width of every vent slot (fully rounded ends)
BACK_VENT_X   = [for (x = [65 : 6 : 135]) x];
BACK_VENT_Y   = [38, 78];
WALL_VENT_Z   = [16, 36];
TOP_VENT_X    = [for (x = [40 : 6 : 154])
                   if (abs(x - M3_HOLES[0].x) >= 7 && abs(x - M3_HOLES[1].x) >= 7) x];
BOTTOM_VENT_X = [125, 131, 137, 143, 149];   // clear of USB_SLOT and FLEX_X

TILT          = 45;
STAND_H       = 60;      // glass bottom-front edge height above the desk
PLATE_T       = 4;
PLATE_X       = [10, LENS_W - 10];   // mount plate / cheek outer faces, tub X
PLATE_Y       = [8, 102];
PLATE_WINDOW  = [62, 135, 33, 83];   // x0, x1, y0, y1: keeps every back-wall vent open
CHEEK_W       = 6;
BASE_Y0       = -10;
BASE_Y1       = 135;
BASE_T        = 6;       // thick enough to bridge the cable notch
RAIL_W        = 16;      // wide enough to carry a foot recess (FOOT_INSET + FOOT_D/2 = 13)
NOTCH         = [10, 4]; // cable notch in front/rear rails, width x height from the floor
FOOT_D        = 10;
FOOT_INSET    = 8;

BED           = 220;

// ── Checks ────────────────────────────────────────────────
assert(SCREW_L - PAD_T >= M3_MIN_PEN && SCREW_L - PAD_T <= M3_MAX_PEN,
       "M3 screw penetration into the display tab out of range");
assert(SCREW_L - PLATE_T - STAND_WASHER_T >= STAND_MIN_ENGAGE
       && SCREW_L - PLATE_T <= PILOT_DEPTH - 1,
       "stand screw too short to hold or long enough to bottom out in the pilot");
assert(LENS_W + 2 * (GAP_SIDE + WALL) <= BED
       && LENS_H + GAP_TOP + GAP_BOTTOM + 2 * WALL <= BED, "tub does not fit the bed");
assert(BASE_Y1 - BASE_Y0 <= BED && (PLATE_X[1] - PLATE_X[0]) <= BED, "stand does not fit the bed");
assert(NOTCH[1] < BASE_T, "cable notch cuts through the base rails");

// Tipping: smallest normal push on the glass top edge that tips the stand
// backward about the rear foot line. Moments in N·mm.
M_DISPLAY   = 0.30;   // kg; 336 g incl. packaging
M_PI        = 0.06;   // kg; Pi 46 g + heatsinks
M_TUB       = 0.13;   // kg, estimate
M_STAND     = 0.12;   // kg, estimate
Y_DISPLAY   = 53;     // world COM Y of display + Pi
Y_TUB       = 56.6;   // world COM Y of tub
Y_STAND     = 60;     // world COM Y of stand
G           = 9.81;
YR          = BASE_Y1 - FOOT_INSET;                  // rear foot line
Y_T         = cos(TILT) * LENS_H;                     // glass top edge, world Y (78.3)
Z_T         = STAND_H + sin(TILT) * LENS_H;           // glass top edge, world Z (138.3)
F_TIP = ((M_DISPLAY + M_PI) * G * (YR - Y_DISPLAY)
         + M_TUB * G * (YR - Y_TUB) + M_STAND * G * (YR - Y_STAND))
        / (sin(TILT) * Z_T + cos(TILT) * (Y_T - YR));
echo(F_TIP = F_TIP);
assert(F_TIP >= 5, "stand tips under a light touch");

// ── Helpers ───────────────────────────────────────────────
// 2D rounded rectangle by corner coordinates.
module rrect(x0, y0, x1, y1, r) {
  translate([x0 + r, y0 + r]) offset(r = r) square([x1 - x0 - 2 * r, y1 - y0 - 2 * r]);
}

// Rounded box along Z: centre (cx, cy), size w x h, corner r, from z0 to z1.
module zslot(cx, cy, w, h, r, z0, z1) {
  hull() for (sx = [-1, 1], sy = [-1, 1])
    translate([cx + sx * (w / 2 - r), cy + sy * (h / 2 - r), z0]) cylinder(r = r, h = z1 - z0);
}

// Rounded box along Y: centre (cx, cz), size w (X) x h (Z), corner r, from y0 to y1.
module yslot(cx, cz, w, h, r, y0, y1) {
  hull() for (sx = [-1, 1], sz = [-1, 1])
    translate([cx + sx * (w / 2 - r), y0, cz + sz * (h / 2 - r)])
      rotate([-90, 0, 0]) cylinder(r = r, h = y1 - y0);
}

// ── Reference model ───────────────────────────────────────
// Solid ghost of display + Pi + keep-outs, tub coordinates.
module term_ref() {
  // glass (thick case)
  linear_extrude(GLASS_T) rrect(0, 0, LENS_W, LENS_H, LENS_R);
  // LCD module / frame
  translate([FRAME[0], FRAME[1], GLASS_T])
    cube([FRAME[2], FRAME[3], MODULE_BACK_Z - GLASS_T]);
  // steel tabs (stop 0.01 short of the posts: no coincident face)
  for (h = M3_HOLES)
    translate([h.x - TAB_SIZE.x / 2, h.y - TAB_SIZE.y / 2, MODULE_BACK_Z])
      cube([TAB_SIZE.x, TAB_SIZE.y, TAB_Z - 0.01 - MODULE_BACK_Z]);
  // Pi keep-out: board, adapter board, standoffs, heatsinks, jumpers, overhangs
  translate([PI_ORIGIN.x - 4, PI_ORIGIN.y - 4, MODULE_BACK_Z])
    cube([PI_W + 8, PI_H + 8, MAX_STACK_Z - MODULE_BACK_Z]);
  // DSI ribbon U keep-out
  translate([40, PI_ORIGIN.y, TAB_Z]) cube([PI_ORIGIN.x - 40, PI_H, 35 - TAB_Z]);
  // display flex wrapping the glass bottom edge
  translate([FLEX_X[0], -1.9, 0]) cube([FLEX_X[1] - FLEX_X[0], 4 + 1.9, 10]);
  // USB-C plug corridor down to the inner face of the bottom wall
  translate([USBC_X - PLUG_W / 2, -1.9, USBC_Z - PLUG_H / 2])
    cube([PLUG_W, PI_ORIGIN.y - 1.6 + 1.9, PLUG_H]);
}

// ── Tub ───────────────────────────────────────────────────
module tub() {
  difference() {
    union() {
      // shell
      difference() {
        translate([0, 0, SKIRT_FRONT_Z])
          linear_extrude(OUTER_BACK_Z - SKIRT_FRONT_Z)
            rrect(-(GAP_SIDE + WALL), -(GAP_BOTTOM + WALL),
                  LENS_W + GAP_SIDE + WALL, LENS_H + GAP_TOP + WALL,
                  LENS_R + GAP_SIDE + WALL);
        translate([0, 0, SKIRT_FRONT_Z - 1])
          linear_extrude(INNER_BACK_Z - SKIRT_FRONT_Z + 1)
            rrect(-GAP_SIDE, -GAP_BOTTOM, LENS_W + GAP_SIDE, LENS_H + GAP_TOP,
                  LENS_R + GAP_SIDE);
      }
      // display posts
      for (h = M3_HOLES)
        translate([h.x, h.y, TAB_Z]) cylinder(d = POST_D, h = INNER_BACK_Z + 0.01 - TAB_Z);
      // stand bosses
      for (b = STAND_BOSS_XY)
        translate([b.x, b.y, INNER_BACK_Z - STAND_BOSS_L]) cylinder(d = STAND_BOSS_D, h = STAND_BOSS_L);
    }
    // display screws: clearance through the pad, counterbore open to the back
    for (h = M3_HOLES) {
      translate([h.x, h.y, TAB_Z - 1]) cylinder(d = M3_CLEAR, h = PAD_T + 1.01);
      translate([h.x, h.y, TAB_Z + PAD_T]) cylinder(d = CBORE_D, h = OUTER_BACK_Z + 1 - TAB_Z - PAD_T);
    }
    // stand screw pilots, blind (1 mm floor)
    for (b = STAND_BOSS_XY)
      translate([b.x, b.y, OUTER_BACK_Z - PILOT_DEPTH])
        cylinder(d = M3_PILOT, h = PILOT_DEPTH + 1);
    // USB-C slot through the bottom wall
    yslot(USBC_X, USBC_Z, USB_SLOT.x, USB_SLOT.y, 1, -(GAP_BOTTOM + WALL) - 1, -GAP_BOTTOM + 1);
    // back-wall vents over the Pi
    for (x = BACK_VENT_X)
      zslot(x, (BACK_VENT_Y[0] + BACK_VENT_Y[1]) / 2, VENT_W, BACK_VENT_Y[1] - BACK_VENT_Y[0],
            VENT_W / 2, INNER_BACK_Z - 1, OUTER_BACK_Z + 1);
    // top-wall vents
    for (x = TOP_VENT_X)
      yslot(x, (WALL_VENT_Z[0] + WALL_VENT_Z[1]) / 2, VENT_W, WALL_VENT_Z[1] - WALL_VENT_Z[0],
            VENT_W / 2, LENS_H + GAP_TOP - 1, LENS_H + GAP_TOP + WALL + 1);
    // bottom-wall vents
    for (x = BOTTOM_VENT_X)
      yslot(x, (WALL_VENT_Z[0] + WALL_VENT_Z[1]) / 2, VENT_W, WALL_VENT_Z[1] - WALL_VENT_Z[0],
            VENT_W / 2, -(GAP_BOTTOM + WALL) - 1, -GAP_BOTTOM + 1);
  }
}

// Back face on the bed. rotate, never mirror (mirror makes a mirror-image part).
module tub_print() {
  translate([GAP_SIDE + WALL, LENS_H + GAP_TOP + WALL, OUTER_BACK_Z]) rotate([180, 0, 0]) tub();
}

// ── Stand ─────────────────────────────────────────────────
// World: X across, Y backward from the user, Z up.
// Tub (x, y, z) -> world (-x, 0.707(y+z), 60 + 0.707(y-z)): glass bottom-front
// edge at height STAND_H, screen leaning back TILT, back face facing down/back.
module in_use() {
  translate([0, 0, STAND_H]) rotate([-TILT, 0, 0]) rotate([0, 0, 180]) rotate([90, 0, 0]) children();
}

// Slab behind the tub back face, tub coordinates.
module plate_slab(x0, x1) {
  translate([x0, PLATE_Y[0], OUTER_BACK_Z]) cube([x1 - x0, PLATE_Y[1] - PLATE_Y[0], PLATE_T]);
}

module stand() {
  base_x0 = -PLATE_X[1];   // world X of the cheek outer faces
  base_x1 = -PLATE_X[0];
  intersection() {
    difference() {
      union() {
        // mount plate
        in_use() difference() {
          plate_slab(PLATE_X[0], PLATE_X[1]);
          for (b = STAND_BOSS_XY)
            translate([b.x, b.y, OUTER_BACK_Z - 1]) cylinder(d = M3_CLEAR, h = PLATE_T + 2);
          translate([PLATE_WINDOW[0], PLATE_WINDOW[2], OUTER_BACK_Z - 1])
            cube([PLATE_WINDOW[1] - PLATE_WINDOW[0], PLATE_WINDOW[3] - PLATE_WINDOW[2], PLATE_T + 2]);
        }
        // cheeks: plate edge strip hulled to its floor footprint. The footprint
        // is the strip's projection written out exactly; projection() goes
        // through fixed-point 2D and leaves a 1e-9 sliver against the base.
        for (xs = [[PLATE_X[0], PLATE_X[0] + CHEEK_W], [PLATE_X[1] - CHEEK_W, PLATE_X[1]]])
          hull() {
            in_use() plate_slab(xs[0], xs[1]);
            fy0 = cos(TILT) * (PLATE_Y[0] + OUTER_BACK_Z);
            fy1 = cos(TILT) * (PLATE_Y[1] + OUTER_BACK_Z + PLATE_T);
            translate([-xs[1], fy0, 0]) cube([xs[1] - xs[0], fy1 - fy0, BASE_T]);
          }
        // base frame, open centre
        difference() {
          translate([base_x0, BASE_Y0, 0]) cube([base_x1 - base_x0, BASE_Y1 - BASE_Y0, BASE_T]);
          translate([base_x0 + RAIL_W, BASE_Y0 + RAIL_W, -1])
            cube([base_x1 - base_x0 - 2 * RAIL_W, BASE_Y1 - BASE_Y0 - 2 * RAIL_W, BASE_T + 2]);
        }
      }
      // cable notches under the front and rear rails
      translate([-USBC_X - NOTCH.x / 2, BASE_Y0 - 1, -1]) cube([NOTCH.x, BASE_Y1 - BASE_Y0 + 2, NOTCH.y + 1]);
      // rubber-foot recesses
      for (x = [base_x0 + FOOT_INSET, base_x1 - FOOT_INSET], y = [BASE_Y0 + FOOT_INSET, BASE_Y1 - FOOT_INSET])
        translate([x, y, -1]) cylinder(d = FOOT_D, h = 2);
    }
    // floor clip
    translate([-1000, -1000, 0]) cube(2000);
  }
}

// Base on the bed; the plate's 45° underside prints without supports.
module stand_print() {
  translate([PLATE_X[1], -BASE_Y0, 0]) stand();
}

// ── Render ────────────────────────────────────────────────
if (PART == "assembly") {
  color("lightsteelblue") in_use() tub();
  color("dimgray") in_use() term_ref();
  color("orange") stand();
} else if (PART == "tub_print") {
  tub_print();
} else if (PART == "stand_print") {
  stand_print();
} else if (PART == "collide") {
  intersection() { tub(); term_ref(); }
} else if (PART == "ref") {
  term_ref();
} else {
  assert(false, str("unknown PART ", PART));
}
