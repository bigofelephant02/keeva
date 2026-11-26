#ifndef KEELUNE_ACCEPTANCE_PROBE_H
#define KEELUNE_ACCEPTANCE_PROBE_H
#include <stdint.h>
/* Internal acceptance-storage-probe build only. Not part of the product ABI.
 * ABI version 1. Stages: 0 partial temp, 1 temp synced, 2 backup synced,
 * 3 intent synced, 4 before publish, 5 published, 6 directory synced, 7 cleaned.
 * Watches only vault.kdbx on the arming OS thread, at most once per arm.
 * Callback/context are borrowed until same-thread disarm; no Core reentry,
 * cross-thread release or asynchronous callback. Keep context alive in save.
 * Arm returns KL_OK, KL_INVALID_ARGUMENT or KL_CONFLICT (already armed).
 * Panic guards may return KL_INTERNAL.
 * Disarm is idempotent and synchronous; no later callback on that thread.
 * Observer supplies no IO authority and does not bypass epoch/fence checks. */
typedef void (*KlAcceptanceStageCallback)(void *context, uint32_t stage);
uint32_t kl_acceptance_probe_abi_version(void);
uint32_t kl_acceptance_probe_arm(uint32_t stage, KlAcceptanceStageCallback callback, void *context);
uint32_t kl_acceptance_probe_disarm(void);
#endif
