#!/bin/sh
# bm25-a55-pin.sh -- the DE25 CPU contract: everything that is Linux runs on
# the two Cortex-A55s (cpu0, cpu1); the A76s are reserved (cpu2 = Emu68's M68K, cpu3 = Emu68's PPC / the ARM half
# of our 3D card). User space gets cpu0-1 from systemd itself (bm25-cpu-contract.conf: CPUAffinity=0-1). This moves
# what systemd cannot reach:
#   - every IRQ, and the default for the ones requested later (default_smp_affinity = 3);
#   - the unbound workqueues (their cpumask = 3);
#   - every kernel thread that may run anywhere (kthreadd, jbd2, kswapd, kcompactd, the workqueue rescuers...):
#     the kernel starts them on all CPUs, not on PID 1's mask. Per-CPU threads (one CPU in their list) are left
#     alone, and so is a thread already inside cpu0-1 (stock Main pins itself to cpu1, as upstream does).
# The A76s are NOT offlined (the core load after that hung in the SDM, a power cycle).
# Run as root by bm25-a76-reserve.service at sysinit, and by NetworkManager's dispatcher (50-bm25-irq-a55) after
# every activation: eth0's per-queue IRQs only exist once it opens, and stmmac pins queue N to cpu N % 4.
# Board path: /usr/local/sbin/bm25-a55-pin.sh (root:root 0755).
# Ruben Aparicio (@raparici).
echo 3 > /proc/irq/default_smp_affinity
for f in /proc/irq/*/smp_affinity_list; do echo 0-1 > "$f" 2>/dev/null; done
echo 3 > /sys/devices/virtual/workqueue/cpumask 2>/dev/null
# cat, not awk's own file list: a thread that exits under the glob must not end the walk (mawk stops there).
cat /proc/[0-9]*/task/[0-9]*/status 2>/dev/null | awk '/^Pid:/ { t = $2 } /^Cpus_allowed_list:/ { print t, $2 }' |
while read -r t l; do
	case "$l" in 0|1|2|3|0-1) continue ;; esac
	taskset -p -c 0-1 "$t" >/dev/null 2>&1
done
exit 0
