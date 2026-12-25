// "Listening to ZYRUNE" on Discord from the iPhone: a thin C layer over Discord's Social SDK (cdiscord.h),
// with plain strings Swift can pass straight in. Call everything from the main thread.
#pragma once
#include <stdint.h>

int zy_discord_available(void);   // opens the SDK the first time; 0 if it can't be opened
void zy_discord_start(uint64_t app_id);
void zy_discord_token(const char* token);
void zy_discord_disconnect(void);
int zy_discord_status(void);   // 3: ready
void zy_discord_tick(void);
void zy_discord_show(const char* title, const char* artist, const char* album, const char* cover, uint64_t start_ms, uint64_t end_ms);
void zy_discord_clear(void);
const char* zy_discord_problem(void);   // the latest error, "" when none
