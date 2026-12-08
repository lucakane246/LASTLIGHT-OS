#!/usr/bin/env bash
# Build the firmware and the board bitstream from the exported source tree.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

cross=${CROSS_COMPILE:-riscv64-unknown-elf-}
out=build/rebuilt
mkdir -p "$out"

awk -F '\t' '
    { name[NR] = $1; description[NR] = $3 }
    END {
        printf "enum { "
        for (i = 1; i <= NR; i++) printf "%sMODULE_%s", (i > 1 ? ", " : ""), name[i]
        print " };"
        print "static const char *const modules[] = {"
        for (i = 1; i <= NR; i++) printf "    \"%s\",\n", name[i]
        print "};"
        print "static const char *const board_descriptions[] = {"
        for (i = 1; i <= NR; i++) printf "    \"%s\",\n", description[i]
        print "};"
    }
' ../shared/menu.tsv > build/interface.h

"${cross}gcc" -march=rv32i -mabi=ilp32 -Oz -Wall -Wextra -Werror \
    -ffreestanding -fno-builtin -fno-pic -msmall-data-limit=0 \
    -flto -nostdlib -Wl,--gc-sections,-Map=build/monitor.map \
    -Ibuild -ffunction-sections -fdata-sections -T firmware/monitor.ld \
    firmware/start.S firmware/monitor.c -lgcc -o build/monitor.elf

write_banks() {
    local section=$1 fill=$2
    shift 2
    local blob="$out/$section.bin"
    "${cross}objcopy" -O binary -j ".$section" build/monitor.elf "$blob"
    if (( $(wc -c < "$blob") > 8192 * $# )); then
        printf '%s exceeds the allocated memory banks\n' "$section" >&2
        return 1
    fi
    od -An -v -tx4 --endian=little "$blob" | awk -v fill="$fill" -v files="$*" '
        BEGIN { banks = split(files, file, " ") }
        { for (i = 1; i <= NF; i++) print $i > file[1 + int(words++ / 2048)] }
        END { while (words < 2048 * banks) print fill > file[1 + int(words++ / 2048)] }
    '
}

write_banks text 00000013 program.hex build/program_{upper,extra,top,fifth,sixth}.hex
write_banks data 00000000 build/program_{data,data_upper}.hex

yosys -Q -T -l "$out/synthesis.log" -p \
    "read_verilog rtl/*.v third_party/usb_hid_host/rtl/usb_hid_host.v; synth_gowin -top board_video_top -family gw2a -json $out/synth.json; check -assert" \
    > "$out/yosys.stdout"
nextpnr-himbaechel --device 'GW2AR-LV18QN88C8/I7' --freq 27 --seed 1 \
    --json "$out/synth.json" --write "$out/routed.json" --sdc board_video.sdc \
    --report "$out/timing.json" -o family=GW2A-18C -o cst=board_video.cst \
    > "$out/place-route.log" 2>&1
gowin_pack -d GW2A-18C --sspi_as_gpio -o "$out/cyberdeck.fs" "$out/routed.json" \
    > "$out/pack.log" 2>&1
test -s "$out/cyberdeck.fs"
sha256sum "$out/cyberdeck.fs"
