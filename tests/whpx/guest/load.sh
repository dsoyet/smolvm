#!/bin/sh
# Runs in an empty, disposable bare machine. Independent of the exec probes.
set -eu
cd /workspace
mode=$1
if [ "$mode" = symbols ]; then
    cat /proc/kallsyms >/probe/kallsyms
    cat /sys/devices/system/clockevents/clockevent*/current_device >/probe/timers
    cat /proc/interrupts >/probe/interrupts
    exit
fi
if [ "$mode" = output ]; then
    head -c 262144 /dev/zero
    head -c 262144 /dev/zero >&2
    exit
fi
workers=$2
mib=$3
mkdir -p /tmp/lab
report() {
    while :; do
        read -r t rest </proc/uptime
        echo "$t" >/probe/tick.next
        mv /probe/tick.next /probe/tick
        sleep 1
    done
}
observe() {
    while :; do
        {
            head -1 /proc/stat
            if [ -f /probe/interrupts ]; then
                grep '^cpu[0-9]' /proc/stat
                grep -E 'HVS:|RES:|CAL:|TLB:|virtio' /proc/interrupts || :
            fi
            grep -E 'Mem(Total|Available)|SwapFree' /proc/meminfo
            cat /proc/loadavg /proc/pressure/memory
            grep '^oom_kill ' /proc/vmstat || :
            ps | head -80
            dmesg | tail -30
        } >/probe/guest.next
        mv /probe/guest.next /probe/guest
        sleep 5
    done
}
work() {
    i=0
    while :; do
        case "$1" in
            cpu) head -c 16777216 /dev/zero | sha256sum >/dev/null ;;
            memory)
                awk -v n="$((mib / 4))" 'BEGIN {
                    block=sprintf("%65535s","x")
                    for(i=0;i<n*16;i++) a[i]=block i
                    for(i=0;i<n*16;i++) if(substr(a[i],65536)!=i) exit 1
                }' ;;
            disk)
                dd if=/dev/zero of=block bs=1M count=8 conv=fsync status=none
                dd if=block of=/dev/null bs=1M iflag=direct status=none
                offset=$((RANDOM % 2048))
                dd if=/dev/urandom of=block bs=4096 count=1 seek="$offset" conv=notrunc,fsync status=none
                dd if=block of=/dev/null bs=4096 count=1 skip="$offset" iflag=direct status=none ;;
            files)
                mkdir batch
                for k in $(seq 512); do echo "$k" >"batch/$k"; done
                find batch -type f -exec stat {} + >/dev/null
                rm -r batch ;;
            idle|agent|network) sleep 1 ;;
        esac
        i=$((i+1))
        echo "$i" >"/tmp/next-$2"
        mv "/tmp/next-$2" "/tmp/lab/$2"
    done
}
report &
observe &
case "$mode" in
    network|mixed) nc -lk -p 8080 -e cat & ;;
esac
case "$mode" in
    single) work cpu cpu1 & ;;
    cpu|mixed) for j in $(seq "$workers"); do work cpu "cpu$j" & done ;;
esac
case "$mode" in
    mixed) work memory memory & work disk disk & ;;
    single|cpu) ;;
    *) work "$mode" "$mode" & ;;
esac
while :; do
    for f in /tmp/lab/*; do
        [ -s "$f" ] || continue
        read -r n <"$f" || continue
        echo "${f##*/}=$n"
    done >/probe/progress.next
    mv /probe/progress.next /probe/progress
    sleep 1
done
