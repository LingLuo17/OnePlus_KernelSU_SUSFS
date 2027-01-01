#!/usr/bin/env bash
# Record what the wrapper passes to a vendor Makefile, without compiling a kernel.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
cat > Makefile <<'EOF'
ifneq ($(LD)|$(HOSTLD),$(CURDIR)/ld-wrapper|$(CURDIR)/ld-wrapper)
$(error inconsistent linker paths)
endif
ifneq ($(O),out)
$(error wrong output path)
endif
ifneq ($(KBUILD_GENDWARFKSYMS_STABLE),1)
$(error missing stable gendwarfksyms mode)
endif
$(file >goals,$(MAKECMDGOALS))
$(file >flags,$(KCFLAGS)|$(KCPPFLAGS)|$(V)|$(CONFIG_FAKE_DISABLE))
$(file >install,$(INSTALL_MOD_PATH))
gki_defconfig olddefconfig headers headers_install prepare Image modules modules_install: ;
EOF
export OP_BRANCH=wild/sm8550 BUILD_INPUT_DEBUG=false BUILD_INPUT_OPTIMIZE_LEVEL=O2
export KCFLAGS=-DEXISTING KCPPFLAGS=-DCPP OUT=out
unset CONFIG_FAKE_DISABLE V INSTALL_MOD_PATH KBUILD_GENDWARFKSYMS_STABLE
kbuild=(make -s -f "$root/kernel/Makefile")
for goal in gki_defconfig olddefconfig headers; do
  "${kbuild[@]}" "$goal"
  grep -Fxq "$goal" goals
  grep -Fxq -- '-DEXISTING|-DCPP||' flags
done
"${kbuild[@]}" warmup
grep -Fxq 'headers_install prepare' goals
"${kbuild[@]}" -j2 image
grep -Fxq Image goals
grep -Fxq -- '-DEXISTING -Wno-error -pipe -O2|-DCPP -DCONFIG_OPTIMIZE_INLINING||' flags

export OP_BRANCH=wild/sm8850 BUILD_INPUT_DEBUG=true BUILD_INPUT_OPTIMIZE_LEVEL=O3
export CONFIG_FAKE_DISABLE='CONFIG_TEST_A CONFIG_TEST_B'
"${kbuild[@]}" -j2 image
grep -Fxq 'Image modules' goals
grep -Fxq -- '-DEXISTING -Wno-error -pipe -mcpu=oryon-1 -O3|-DCPP -DCONFIG_OPTIMIZE_INLINING|1|CONFIG_TEST_A CONFIG_TEST_B' flags
"${kbuild[@]}" modules_install
grep -Fxq modules_install goals
grep -Eq '/out/install$' install
if BUILD_INPUT_OPTIMIZE_LEVEL=invalid "${kbuild[@]}" image 2>/dev/null; then exit 1; fi
echo 'Kbuild forwarding tests passed'
