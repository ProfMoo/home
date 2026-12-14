// NF-A8 to Tesla T4. Millimetres. Print fan face down.
// Looking from fan toward rear: +X right, Y above chassis floor, Z airflow.
part = "assembly";         // [duct,spacer,assembly]
fan_count = 2;         // [1,2]
spacing = 5;           // sealed spacer between fans
gap = 92.075;          // crossbar to card
fan_depth = 25;
bar_clearance = 3;
seal = 1;              // compressed thickness of foam on outlet face
mouth_w = 57.15;       // outside dimensions of mating face
mouth_h = 19.05;
floor_to_card = 63.5;
right_overhang = 3/16 * 25.4; // GPU right edge beyond fan, viewed from front
offset_x = (80 - mouth_w)/2 + right_overhang;
wall = 2;
plate = 3;
pitch = 71.5;
hole = 4.6;
skids = true;          // disable if floor has obstructions

stack = fan_count * fan_depth + (fan_count - 1) * spacing;
length = gap - stack - bar_clearance - seal;
eps = 0.05;
$fn = 120;
assert(length > plate + 5 && min(mouth_w, mouth_h) > 2*wall);

// Match inner and outer loft stations.
module loft(inset) {
    hull() {
        translate([0, 40, plate-eps])
            cylinder(h=eps, r=39.5-inset);
        translate([offset_x-mouth_w/2+inset, floor_to_card+inset, length-1])
            cube([mouth_w-2*inset, mouth_h-2*inset, 1]);
    }
}

module mounting_holes(depth) {
    for (x = [-pitch/2, pitch/2], y = [40-pitch/2, 40+pitch/2])
        translate([x, y, -eps]) cylinder(h=depth+2*eps, d=hole);
}

module frame(depth) {
    difference() {
        translate([-40, 0, 0]) cube([80, 80, depth]);
        translate([0, 40, -eps]) cylinder(h=depth+2*eps, r=38.5);
        mounting_holes(depth);
    }
}

module duct() {
    difference() {
        union() {
            translate([-40, 0, 0]) cube([80, 80, plate]);
            loft(0);
            // Support the assembly on the floor, not on the PCIe riser.
            if (skids)
                for (x = [-22, 22])
                    translate([x-3, 0, 0]) cube([6, 4, length-6]);
        }
        translate([0, 40, -eps]) cylinder(h=plate+eps, r=39.5-wall);
        loft(wall);
        translate([offset_x-mouth_w/2+wall, floor_to_card+wall, length-1])
            cube([mouth_w-2*wall, mouth_h-2*wall, 1+eps]);
        mounting_holes(plate);
    }
}

if (part == "duct") duct();
else if (part == "spacer") frame(spacing);
else if (part == "assembly") {
    duct();
    for (i = [0:fan_count-1])
        translate([0, 0, -fan_depth-i*(fan_depth+spacing)])
            color("Tan") frame(fan_depth);
    if (fan_count == 2)
        translate([0, 0, -fan_depth-spacing]) color("SteelBlue") frame(spacing);
}
