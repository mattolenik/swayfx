#include "sway/commands.h"
#include "sway/config.h"
#include "util.h"

struct cmd_results *cmd_divider_hint(int argc, char **argv) {
	struct cmd_results *error = NULL;
	if ((error = checkarg(argc, "divider_hint", EXPECTED_EQUAL_TO, 1))) {
		return error;
	}

	// The hint that is on screen goes when the pointer next moves
	config->divider_hint = parse_boolean(argv[0], config->divider_hint);

	return cmd_results_new(CMD_SUCCESS, NULL);
}
