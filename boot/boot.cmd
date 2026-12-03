# boot.cmd -- Misterio-DE25: the U-Boot script on the SD card's FAT partition (boot.scr.uimg). U-Boot's distro boot
# runs it from the partition it found it on; it loads Linux and the device tree from there and starts Linux. The FPGA
# bridges are not enabled here: Linux configures the core, and the bridges are opened once that is done.
#
# Which kernel: by default `Image` and `socfpga_agilex5_de25_nano.dtb`.
#  - kernel-default.txt (optional) names another pair, as `bm_kernel=<file>` and `bm_fdt=<file>` lines: the kernel
#    the card boots from now on.
#  - kernel-once.txt (optional, same format) names a pair to boot ONE time: this script deletes the file before it
#    starts that kernel, so any reset after it (a panic, the watchdog, a power cycle) boots the default again. That
#    try also gets `panic=10`, so a kernel that panics resets on its own.
#  - A pair that does not load falls back to `Image` + `socfpga_agilex5_de25_nano.dtb`.
# /proc/cmdline ends with `bm25.kernel=<file>`: the kernel this script started.
# Ruben Aparicio (@raparici). GPL-3.0-or-later.
# Build: mkimage -f boot.its boot.scr.uimg
echo "Misterio-DE25: loading Linux from mmc 0:1"
setenv bm_kernel Image
setenv bm_fdt socfpga_agilex5_de25_nano.dtb
setenv bm_extra
setenv bm_txt 0x88000000
if test -e mmc 0:1 kernel-default.txt; then
	if fatload mmc 0:1 ${bm_txt} kernel-default.txt; then
		env import -t ${bm_txt} ${filesize} bm_kernel bm_fdt
		echo "Misterio-DE25: kernel-default.txt: ${bm_kernel} ${bm_fdt}"
	fi
fi
if test -e mmc 0:1 kernel-once.txt; then
	if fatload mmc 0:1 ${bm_txt} kernel-once.txt; then
		if fatrm mmc 0:1 kernel-once.txt; then
			env import -t ${bm_txt} ${filesize} bm_kernel bm_fdt
			setenv bm_extra panic=10
			echo "Misterio-DE25: kernel-once.txt (removed): ${bm_kernel} ${bm_fdt}"
		else
			echo "Misterio-DE25: kernel-once.txt could not be removed: not trying it"
		fi
	fi
fi
if fatload mmc 0:1 ${kernel_addr_r} ${bm_kernel}; then
	if fatload mmc 0:1 ${fdt_addr_r} ${bm_fdt}; then
		setenv bootargs root=${mmcroot} rw rootwait console=ttyS0,115200 ${bm_extra} bm25.kernel=${bm_kernel}
		booti ${kernel_addr_r} - ${fdt_addr_r}
	fi
fi
echo "Misterio-DE25: ${bm_kernel} / ${bm_fdt} did not start: booting Image"
fatload mmc 0:1 ${kernel_addr_r} Image
fatload mmc 0:1 ${fdt_addr_r} socfpga_agilex5_de25_nano.dtb
setenv bootargs root=${mmcroot} rw rootwait console=ttyS0,115200 bm25.kernel=Image
booti ${kernel_addr_r} - ${fdt_addr_r}
