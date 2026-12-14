# Tesla T4 Cooling Plan for pve5

The T4 in the Supermicro SYS-6028U-TR4T+ reached 84°C with no VM assigned. IPMI previously logged 96°C. Goal: cool the GPU independently of the CPU fans.

## 1. Duct Two Front Intake Fans

Mount the two existing NF-A8s in series on FAN1 and FAN2, both blowing toward the rear. Use one PWM-blocking adapter per fan for full speed while keeping RPM monitoring. FAN3 and FAN4 stay on zone 0 for CPU control.

**Revise the duct before printing.** The [current design](../hardware/pve5/t4-duct.scad) seals against the stock passive heatsink. With the active cooler installed, redirect air underneath the card toward its fan. Keep the [5 mm spacer](../hardware/pve5/t4-spacer-dual.stl) and check fit within the 92 mm gap.

### Parts for Step 1

- Reuse 2 × [Noctua NF-A8 PWM](https://www.noctua.at/en/products/nf-a8-pwm).
- Buy 2 × [4-pin to 3-pin adapters](https://www.coolerguys.com/products/4-pin-pwm-to-3-pin-standard-fan-adapter) ($0.95 each).
- Print the revised duct and spacer in ASA or ABS. For a 3 mm flange, use 4 × M4 × 65 mm button-head bolts and nuts.

## 2. Install the N3rdware Active Cooler

Follow the [installation guide](https://n3rdware.com/knowledge-base/manuals/tesla-t4-p4-active-cooler). Connect the cooler to FAN7 using the included adapter. Pair the four chassis fans on FAN5 and FAN6 with a PWM-blocking adapter **before** each splitter. Each pair reports one RPM reading.

This leaves zone 1 controlling only the GPU cooler, with FAN8 spare. Start at full speed. With the lid closed, monitor `GPU1 Temp` at idle and under sustained load before reducing speed. Zone 1 won't automatically follow GPU temperature without a configured fan curve.

### Parts for Step 2

- Buy the [N3rdware Tesla T4/P4 active cooler](https://n3rdware.com/gpu-coolers/testa-t4-p4-active-cooler) ($99, base kit only) and [Noctua NT-H2 thermal paste](https://www.noctua.at/en/products/nt-h2-3-5g).
- Reuse 2 × [Noctua PWM splitters](https://www.noctua.at/en/products/na-syc1) from the NF-A8 kits. Buy 2 more [PWM-blocking adapters](https://www.coolerguys.com/products/4-pin-pwm-to-3-pin-standard-fan-adapter) (4 total).

## 3. TODO: Add Rear Exhaust Only if Needed

If steps 1 and 2 can't sustain the workload without thermal throttling at acceptable noise levels, design a removable rear bracket that clears the X550-T2 ports. FAN9 on the riser reported RPM but ignored zone changes. Verify the external socket pinout before using it, or use FAN8 to share zone 1.

### Parts for Step 3

Defer purchase until measured: [Noctua NF-A6x25 PWM](https://www.noctua.at/en/products/nf-a6x25-pwm), 60 mm grille, printed bracket and mounting hardware.

## Context For AI

- **Status:** Steps 1–2 are planned, not verified installed. Ask before running commands on the server or changing fan settings. Confirm the active cooler's intake position before revising the duct.
- **Host:** `pve5` (BMC `192.168.1.187`), X10DRU-i+ board, CSE-829UAC-R1K02-T chassis, no factory air shroud. T4 at `82:00.0` was bound to `vfio-pci` in D3hot. Passthrough to `moody-good` (VM 1102) was commented out in `infrastructure/main.tf`. Recheck before assuming `nvidia-smi` is available.
- **Thermals:** BMC `GPU1 Temp` thresholds are 85/93/96°C. Previous `No Reading` after high temperatures doesn't prove GPU shutdown. Compare idle and load temperatures, power, throttling and noise with the lid closed. See [fan notes](fans.md) for the original wiring and zone settings.
- **CAD:** Set `fan_count = 2` and `part = "assembly"` in the OpenSCAD source to preview. Both duct STLs target the passive cooler. Looking front to rear, its 57.15 × 19.05 mm end sat 63.5 mm above the floor, with its right edge 4.76 mm right of the fan's. Crossbar-to-card gap: 92.075 mm. Two 25 mm fans plus spacer leave 37.075 mm before clearances. Recheck dimensions after the swap.
- **Rear exhaust:** RSC-W2-66 rev 1.01 riser J3 reported FAN9 at 2,200 RPM with one NF-A8. Zones 0–3 had no observed effect. Current limit unknown. Before designing a mount, measure rear screw spacing, NIC cable clearance and rack depth. Earlier photos were local Messages attachments, not in Git.
