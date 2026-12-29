static bool name_is_confined_vendor_firmware(const char *name)
{
	static const char * const allowed_roots[] = {
		"../../odm/firmware/",
		"../odm/firmware/",
	};
	size_t i;

	for (i = 0; i < ARRAY_SIZE(allowed_roots); i++) {
		size_t len = strlen(allowed_roots[i]);

		if (strncmp(name, allowed_roots[i], len) != 0)
			continue;
		if (strstr(name + len, "..") != NULL)
			return false;
		return true;
	}

	return false;
}
