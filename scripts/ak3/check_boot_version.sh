  local boot_dump="$AKHOME/.ak3_boot_check.img"
  local boot_dir="$AKHOME/.ak3_boot_check"
  rm -rf "$boot_dir"
  rm -f "$boot_dump"
  if ! dd if="$BLOCK" of="$boot_dump" bs=1048576 2>/dev/null; then
    rm -f "$boot_dump"
    abort "  -> ERROR: Unable to read device boot partition. Abort."
  fi
  dev_ver=$(extract_kernel_version "$boot_dump")
  if [ -z "$dev_ver" ]; then
    mkdir -p "$boot_dir"
    if (cd "$boot_dir" && magiskboot unpack "$boot_dump" >/dev/null 2>&1); then
      [ -f "$boot_dir/kernel" ] && dev_ver=$(extract_kernel_version "$boot_dir/kernel")
    fi
  fi
  if [ -z "$dev_ver" ]; then
    dev_ver=$(grep -oE "Linux version [0-9]+\.[0-9]+\.[0-9]+-android[0-9]+" /proc/version 2>/dev/null | head -n1 | cut -d" " -f3)
  fi
  rm -rf "$boot_dir"
  rm -f "$boot_dump"
