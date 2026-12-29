#include <stdlib.h>
#include <string.h>
#include "sway/commands.h"
#include "sway/config.h"
#include "sway/tree/arrange.h"
#include "sway/tree/container.h"
#include "sway/tree/root.h"

static const char usage[] = "Expected 'border_offset none' or "
	"'border_offset [inset] <x> <y>', whole pixels from -64 to 64";

static void update_iterator(struct sway_container *con, void *data) {
	container_update(con);
}

static bool parse_offset(const char *arg, int *out) {
	char *end;
	long value = strtol(arg, &end, 10);
	*out = value;
	return *arg && !*end && value >= -64 && value <= 64;
}

struct cmd_results *cmd_border_offset(int argc, char **argv) {
	bool set = argc != 1 || strcmp(argv[0], "none") != 0;
	bool inset = false;
	int x = 0, y = 0;
	if (set) {
		inset = argc > 0 && strcmp(argv[0], "inset") == 0;
		if (argc != 2 + inset || !parse_offset(argv[inset], &x)
				|| !parse_offset(argv[inset + 1], &y)) {
			return cmd_results_new(CMD_INVALID, usage);
		}
	}

	config->border_offset.set = set;
	config->border_offset.inset = inset;
	config->border_offset.x = x;
	config->border_offset.y = y;

	if (config->active) {
		// Where the shape is, then which windows show it
		arrange_root();
		root_for_each_container(update_iterator, NULL);
	}

	return cmd_results_new(CMD_SUCCESS, NULL);
}

struct cmd_results *cmd_border_offset_hover(int argc, char **argv) {
	struct cmd_results *error = NULL;
	if ((error = checkarg(argc, "border_offset_hover", EXPECTED_EQUAL_TO, 1))) {
		return error;
	}

	float opacity = 0;
	if (strcmp(argv[0], "none") != 0) {
		char *end;
		opacity = strtof(argv[0], &end);
		if (!*argv[0] || *end || !(opacity >= 0 && opacity <= 1)) {
			return cmd_results_new(CMD_INVALID, "Expected "
				"'border_offset_hover none' or 'border_offset_hover <opacity>', "
				"a number from 0 to 1");
		}
	}

	config->border_offset_hover = opacity;

	if (config->active) {
		root_for_each_container(update_iterator, NULL);
	}

	return cmd_results_new(CMD_SUCCESS, NULL);
}
