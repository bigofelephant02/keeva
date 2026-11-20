#ifndef KEELUNE_LINUX_CONTENT_ACTIONS_H
#define KEELUNE_LINUX_CONTENT_ACTIONS_H

#include <flutter_linux/flutter_linux.h>

void register_content_actions(FlView* view);
bool revoke_sensitive_clipboard();

#endif
