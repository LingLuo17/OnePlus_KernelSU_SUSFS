# Run from the downloaded kernel root with make -f <repo>/kernel/Makefile.
# Leave the vendor Makefile and its Kbuild object lists in charge of compilation.
.DEFAULT_GOAL := image
OUT ?= out
linker := $(CURDIR)/ld-wrapper
kbuild_args := O="$(OUT)" LD="$(linker)" HOSTLD="$(linker)"

# Match Kleaf's KABI handling even when the vendor tree omits _setup_env.sh.
export KBUILD_GENDWARFKSYMS_STABLE := 1

.PHONY: gki_defconfig olddefconfig headers warmup image modules_install

gki_defconfig olddefconfig headers:
	$(MAKE) $(kbuild_args) $@

# Extra flags apply only after configuration and preinit header generation.
opt := $(or $(BUILD_INPUT_OPTIMIZE_LEVEL),O2)
ifeq ($(filter O2 O3,$(opt)),)
$(error Unsupported optimization level '$(opt)')
endif
oryon := wild/sm8750 wild/sm8850 wild/sm8845 wild/sm8975
cpu := $(if $(filter $(oryon),$(OP_BRANCH)),-mcpu=oryon-1)
cflags := $(strip $(KCFLAGS) -Wno-error -pipe $(cpu) -$(opt))
cppflags := $(strip $(KCPPFLAGS) -DCONFIG_OPTIMIZE_INLINING)
targets := Image
ifeq ($(BUILD_INPUT_DEBUG),true)
targets += modules
verbose := V=1
endif

warmup:
	KCFLAGS="$(cflags)" KCPPFLAGS="$(cppflags)" $(MAKE) $(kbuild_args) headers_install prepare

build_args = $(kbuild_args) KCFLAGS="$(cflags)" KCPPFLAGS="$(cppflags)" $(verbose) \
	CONFIG_FAKE_DISABLE="$(CONFIG_FAKE_DISABLE)"

image:
	$(MAKE) $(build_args) $(targets)

modules_install:
	$(MAKE) $(build_args) INSTALL_MOD_PATH="$(abspath $(OUT))/install" modules_install
