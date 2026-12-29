/* Model only the four 64-bit Android KABI slots used by the fragment. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define ANDROID_KABI_RESERVE(n) uint64_t reserved_##n
#define ANDROID_KABI_USE(n, member) union { ANDROID_KABI_RESERVE(n); member; }

struct task_slots {
#include "../kernel/compat/task_struct_kabi.h"
};

_Static_assert(sizeof(struct task_slots) == 32, "unexpected slot count");
_Static_assert(offsetof(struct task_slots, saved_state) == 0, "saved_state slot");
_Static_assert(offsetof(struct task_slots, dmabuf_info) == 8, "dmabuf_info slot");
#ifdef CONFIG_SLIM_SCHED
_Static_assert(offsetof(struct task_slots, sched_prop) == 16, "sched_prop slot");
_Static_assert(offsetof(struct task_slots, scx) == 24, "scx slot");
#else
_Static_assert(offsetof(struct task_slots, reserved_3) == 16, "reserve 3 slot");
_Static_assert(offsetof(struct task_slots, reserved_4) == 24, "reserve 4 slot");
#endif

#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#include "../kernel/compat/mtk_firmware.h"

int main(void)
{
	return !name_is_confined_vendor_firmware("../odm/firmware/audio.bin") ||
		   !name_is_confined_vendor_firmware("../../odm/firmware/audio.bin") ||
		   name_is_confined_vendor_firmware("../other/audio.bin") ||
		   name_is_confined_vendor_firmware("../odm/firmware/../audio.bin");
}
