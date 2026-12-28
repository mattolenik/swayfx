#include <stdlib.h>
#include <string.h>
#include "sway/border_line.h"
#include "sway/commands.h"
#include "sway/config.h"
#include "sway/tree/arrange.h"
#include "sway/tree/container.h"
#include "sway/tree/root.h"

static const char usage[] = "Expected 'border_line none' or 'border_line "
	"<top|bottom|left|right> <linear|smooth|gaussian> <position> <opacity> "
	"[<position> <opacity>]...'";

static void update_iterator(struct sway_container *con, void *data) {
	container_update(con);
}

// A number from 0 to 1
static bool parse_unit(const char *arg, float *out) {
	char *end;
	*out = strtof(arg, &end);
	return *arg && !*end && *out >= 0 && *out <= 1;
}

struct cmd_results *cmd_border_line(int argc, char **argv) {
	struct cmd_results *error = NULL;
	if ((error = checkarg(argc, "border_line", EXPECTED_AT_LEAST, 1))) {
		return error;
	}

	struct border_line line = {0};
	if (strcmp(argv[0], "none") == 0) {
		if (argc != 1) {
			return cmd_results_new(CMD_INVALID, usage);
		}
	} else {
		static const char *edges[] = {"top", "bottom", "left", "right"};
		static const char *curves[] = {"linear", "smooth", "gaussian"};
		// At least one point, and each has a position and an opacity
		if (argc < 4 || argc % 2 != 0) {
			return cmd_results_new(CMD_INVALID, usage);
		}
		line.curve = -1;
		for (int i = 0; i < 4; i++) {
			if (strcmp(argv[0], edges[i]) == 0) {
				line.edge = BORDER_LINE_TOP + i;
			}
		}
		for (int i = 0; i < 3; i++) {
			if (strcmp(argv[1], curves[i]) == 0) {
				line.curve = i;
			}
		}
		if (line.edge == BORDER_LINE_NONE || line.curve < 0) {
			return cmd_results_new(CMD_INVALID, usage);
		}
		line.count = (argc - 2) / 2;
		if (line.count > BORDER_LINE_MAX_POINTS) {
			return cmd_results_new(CMD_INVALID,
				"border_line takes %d points at most", BORDER_LINE_MAX_POINTS);
		}
		for (int i = 0; i < line.count; i++) {
			if (!parse_unit(argv[2 + 2 * i], &line.pos[i])
					|| !parse_unit(argv[3 + 2 * i], &line.alpha[i])) {
				return cmd_results_new(CMD_INVALID,
					"Positions and opacities are numbers from 0 to 1");
			}
			if (i > 0 && line.pos[i] < line.pos[i - 1]) {
				return cmd_results_new(CMD_INVALID,
					"The positions must not descend");
			}
		}
	}

	config->border_line = line;

	if (config->active) {
		// The size of the line, then which windows show it, and with which buffer
		arrange_root();
		root_for_each_container(update_iterator, NULL);
	}

	return cmd_results_new(CMD_SUCCESS, NULL);
}
