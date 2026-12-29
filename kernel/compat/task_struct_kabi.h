	ANDROID_KABI_USE(1, unsigned int saved_state);
	ANDROID_KABI_USE(2, struct task_dma_buf_info *dmabuf_info);
#ifdef CONFIG_SLIM_SCHED
	ANDROID_KABI_USE(3, unsigned long sched_prop);
	ANDROID_KABI_USE(4, struct sched_ext_entity *scx);
#else
	ANDROID_KABI_RESERVE(3);
	ANDROID_KABI_RESERVE(4);
#endif
