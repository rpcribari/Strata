# Host tuning layer (GOLEM)

Everything outside the engine that the measured numbers depend on:

- **[`mi50-tuning.service`](mi50-tuning.service) + [`safe-mi50.yaml`](safe-mi50.yaml)** —
  PPTable re-apply at boot (Uclk capped at 1080 MHz, 225 W pinned explicitly)
  and the DPM clock floor (`power_dpm_force_performance_level=high` on device
  `0x66a1` only — never the display GPU). Worth **+15 % decode**, kills the
  bursty-traffic clock oscillation. See the README section "What makes Iridium
  faster", item 1.
- **[`gpu-fancontrol.sh`](gpu-fancontrol.sh) / [fan-control.md](fan-control.md)** —
  GPU-temp-linked chassis fans on the motherboard's Super I/O headers
  (Nuvoton NCT6779 via `nct6775`), including the firmware-fights-you pitfall
  and header current-rating math.

Install order on a fresh box: PPTable profile → mi50-tuning.service →
modules-load.d nct6775 → dip-test headers → fancontrol unit.
