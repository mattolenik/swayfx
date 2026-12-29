#include <string.h>
#include "sway/commands.h"
#include "sway/config.h"
#include "sway/tree/arrange.h"

struct cmd_results *cmd_border_sides(int argc, char **argv) {
	struct cmd_results *error = NULL;
	if ((error = checkarg(argc, "border_sides", EXPECTED_AT_LEAST, 1))) {
		return error;
	}

	uint32_t sides = 0;
	if (argc == 1 && strcmp(argv[0], "all") == 0) {
		sides = BORDER_SIDES_ALL;
	} else if (argc != 1 || strcmp(argv[0], "none") != 0) {
		for (int i = 0; i < argc; i++) {
			if (strcmp(argv[i], "top") == 0) {
				sides |= WLR_EDGE_TOP;
			} else if (strcmp(argv[i], "bottom") == 0) {
				sides |= WLR_EDGE_BOTTOM;
			} else if (strcmp(argv[i], "left") == 0) {
				sides |= WLR_EDGE_LEFT;
			} else if (strcmp(argv[i], "right") == 0) {
				sides |= WLR_EDGE_RIGHT;
			} else {
				return cmd_results_new(CMD_INVALID, "Expected 'border_sides all', "
					"'border_sides none' or 'border_sides <top|bottom|left|right>...'");
			}
		}
	}

	config->border_sides = sides;

	arrange_root();

	return cmd_results_new(CMD_SUCCESS, NULL);
}
