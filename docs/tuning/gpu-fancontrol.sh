#!/usr/bin/env bash
# GPU-temp-linked fan control for GOLEM GPU-cooling fans (post-split wiring).
# Verified mapping: nct6779 pwm4 -> fan4 tach, pwm5 -> fan5 tach.
# One 0.7A 80mm fan per header (split Oct 27 so each stays under header rating).
# The Taichi firmware reasserts smart-fan mode periodically, so this loop
# re-claims manual control every cycle. Curve keys on the HOTTEST MI50 junction.
set -u
HWMON_DIR=/sys/class/hwmon
PWMS=(pwm4 pwm5)          # both GPU fans, driven in lockstep
INTERVAL=5
FLOOR=90    # ~35% — minimum audible-but-quiet
CEIL=255

find_nct() {
  for h in $HWMON_DIR/hwmon*; do
    [ "$(cat $h/name 2>/dev/null)" = nct6779 ] && { echo $h; return; }
  done
}

# Resolve hwmon dirs by device id so a bus re-enumeration can't misfire.
gpu_dirs=()
for h in $HWMON_DIR/hwmon*; do
  [ "$(cat $h/name 2>/dev/null)" = amdgpu ] && \
    grep -q 0x66a1 $h/device/device 2>/dev/null && gpu_dirs+=("$h")
done
[ ${#gpu_dirs[@]} -eq 4 ] || { echo "expected 4 MI50 hwmons, got ${#gpu_dirs[@]}"; exit 1; }
NCT=$(find_nct)
[ -n "$NCT" ] && [ -w "$NCT/pwm4" ] || { echo "nct6779 not writable (modprobe nct6775? root?)"; exit 1; }

while :; do
  # Re-resolve the chip every cycle — its hwmon index can change if it re-registers.
  NCT=$(find_nct)
  if [ -z "$NCT" ]; then
    modprobe nct6775 2>/dev/null
    sleep 3; continue
  fi

  max_j=0
  for g in "${gpu_dirs[@]}"; do
    for t in $g/temp*_label; do
      [ -f "$t" ] || continue
      if grep -q junction "$t"; then
        v=$(cat "${t%_label}_input" 2>/dev/null) || v=0
        (( v > max_j )) && max_j=$v
      fi
    done
  done
  j=$(( max_j / 1000 ))   # °C

  # Piecewise-linear curve on hottest junction:
  #  <=40C -> FLOOR | 40-60 -> FLOOR..140 | 60-75 -> 140..200 | 75-85 -> 200..CEIL | >=85 -> CEIL
  if   (( j <= 40 )); then pwm=$FLOOR
  elif (( j <= 60 )); then pwm=$(( FLOOR + (j-40)*(140-FLOOR)/20 ))
  elif (( j <= 75 )); then pwm=$(( 140 + (j-60)*60/15 ))
  elif (( j <= 85 )); then pwm=$(( 200 + (j-75)*(CEIL-200)/10 ))
  else pwm=$CEIL
  fi

  for P in "${PWMS[@]}"; do
    PWM=$NCT/$P; PWVEN=$NCT/${P}_enable
    # Hysteresis: step up fast, ease down max 15/cycle, deadband ±6.
    cur=$(cat "$PWM" 2>/dev/null) || cur=$FLOOR
    if (( pwm > cur + 6 )); then target=$pwm
    elif (( pwm < cur - 6 )); then target=$(( cur - 15 > pwm ? cur - 15 : pwm ))
    else target=$cur
    fi
    # Re-claim manual mode (firmware fights us) and apply.
    echo 0 > "$PWVEN" 2>/dev/null
    echo "$target" > "$PWM" 2>/dev/null
  done

  sleep $INTERVAL
done
