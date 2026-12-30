// The contract between Blood and the AppKit shim. Text goes across as UTF-8 bytes with a length.
// Lists of fields are separated by NUL, except disk records, which use '/' (no file name has one).
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    SW_EVENT_QUIT = 0,
    SW_EVENT_LOOK = 1,
    SW_EVENT_PILE = 2,
    SW_EVENT_KEEP = 3,
    SW_EVENT_TRASH = 4,
    SW_EVENT_UNDO = 5,
    SW_EVENT_REVIEW = 6,
    SW_EVENT_MOVE = 7,
    SW_EVENT_PUT_BACK = 8,
    SW_EVENT_HOME = 9,
    SW_EVENT_FOLDERS = 10,
    SW_EVENT_ADD_FOLDER = 11,
    SW_EVENT_REMOVE_FOLDER = 12,
};

// Disk. A record is "name/size/modified_ns/device/inode/flags/". flags: 1 regular, 2 link,
// 4 hidden, 8 cloud placeholder, 16 screen capture. Each returns the bytes needed; it copies
// only when they fit.
size_t sw_list(const uint8_t *folder, size_t folder_len, uint8_t *out, size_t out_len);
size_t sw_look(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len);
// SHA-256 as hex. 0 when the file cannot be read.
size_t sw_digest(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len);
size_t sw_trash(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len);
int32_t sw_restore(const uint8_t *from, size_t from_len, const uint8_t *to, size_t to_len);
// The folder macOS saves screenshots in, if the user changed it; otherwise 0 bytes.
size_t sw_screenshot_folder(uint8_t *out, size_t out_len);

// Asks for a folder with the system panel. 0 bytes when cancelled.
size_t sw_choose_folder(uint8_t *out, size_t out_len);

// Window. `testing` allows the SWEEP_DRIVE script, which only fixtures may use.
void sw_app_init(int32_t testing);
int32_t sw_next_event(void);
uint32_t sw_event_argument(void);
int64_t sw_now_seconds(void);

void sw_show_welcome(const uint8_t *folders, size_t folders_len);
void sw_show_scanning(void);
// Three piles, each "count label\0size label\0count\0", then "marked size\0marked count\0".
void sw_show_piles(const uint8_t *text, size_t text_len);
// Header "pile title\0left\0marked size\0marked count\0can undo\0enter\0", then up to eight
// cards "name\0path\0detail\0tag\0". enter: -1 or 1 brings the top card back from a side.
void sw_show_deck(const uint8_t *text, size_t text_len);
// Header "total size\0count\0", then rows "name\0size\0".
void sw_show_summary(const uint8_t *text, size_t text_len);
// "size\0headline\0note\0warning\0can put back\0confetti\0".
void sw_show_result(const uint8_t *text, size_t text_len);
// The card cannot go: it springs back and the message shows.
void sw_refuse(const uint8_t *text, size_t text_len);
