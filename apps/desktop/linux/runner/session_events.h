#ifndef KEELUNE_LINUX_SESSION_EVENTS_H
#define KEELUNE_LINUX_SESSION_EVENTS_H

#include <flutter_linux/flutter_linux.h>

void register_session_events(FlView* view, void* (*open_vault_library)(int flags));

#endif
