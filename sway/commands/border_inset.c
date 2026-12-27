#include "sway/commands.h"
#include "sway/config.h"
#include "sway/tree/arrange.h"
#include "util.h"

struct cmd_results *cmd_border_inset(int argc, char **argv) {
	struct cmd_results *error = NULL;
	if ((error = checkarg(argc, "border_inset", EXPECTED_EQUAL_TO, 1))) {
		return error;
	}

	config->border_inset = parse_boolean(argv[0], config->border_inset);

	arrange_root();

	return cmd_results_new(CMD_SUCCESS, NULL);
}
