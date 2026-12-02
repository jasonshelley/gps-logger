#pragma once
// The anglers: who is on each button, up to MAX_ANGLERS, in button order
// (button 1 is angler 1). The phone app sets them (BLE SET_ANGLER); they're
// kept on the card in /anglers.txt, which is readable and editable by hand:
//
//   # Anglers, in button order: person_id,name,colour
//   1,Jase,blue
//   2,Matt,orange
//
// Each person has a permanent id. A catch is logged with the button, the
// person's id and their name at the time (docs/data-format.md), so button 1
// can be different people over the years and a rename doesn't split anyone's
// history. Ids are never reused: the next one is kept in NVS.
//
// An older file without ids ("Jase,blue") still loads; its anglers get ids 1, 2, ...
// in order. Without the file (or with the card missing) the defaults are
// Jase (1, blue) and Matt (2, orange).

#include <stddef.h>
#include <stdint.h>
#include <time.h>

#include "config.h"

namespace anglers {

enum Colour : uint8_t { Blue, Orange, Green, Purple, Teal, Pink, kColourCount };

struct Angler {
  uint16_t id = 0;  // permanent person id; 0 = not assigned yet (set() assigns one)
  char name[ANGLER_NAME_MAX + 1] = "";
  uint8_t colour = Blue;
};

// Loads /anglers.txt, or the defaults if the card or the file isn't there.
void begin();
// If begin() couldn't read the card, tries again. True if the anglers changed.
bool reloadIfNeeded();

int count();
const Angler& get(int i);
// The angler with this name (case-insensitive), or -1.
int find(const char* name);
// How many catch buttons are fitted (ANGLER_BUTTON_PINS). Anglers past this
// number are shown but have no button yet.
int buttons();

const char* colourName(uint8_t c);
uint32_t colourRgb(uint8_t c);  // 0xRRGGBB, for the screen

// A name is 1 to ANGLER_NAME_MAX characters: letters, digits, spaces, '-', '.'
// and the apostrophe, with no space at either end. The comma is out because
// the logs are CSV, and ':' because an undo comment ends with a time.
bool validName(const char* s, size_t len);

enum class SetResult { Applied, Invalid, SaveFailed };
// Checks the list (1 to MAX_ANGLERS anglers, valid and different names, known
// colours, different ids), saves it to the card and applies it. An angler with
// id 0 keeps the id of a current angler with the same name (ignoring case), or
// gets a new one. On Invalid, 'why' says what's wrong and nothing changes. On
// SaveFailed nothing changes either.
SetResult set(const Angler* list, int n, char* why, size_t whyLen);

// One line for the events stream's "anglers" row: "1:3:Jase:blue|2:7:Matt:orange"
// (button:person_id:name:colour, in button order).
void describe(char* out, size_t len);

// ---- Comments in the old gps*.csv logs (read only by the migration) ----
// A catch row's comment is "<name> catch". An undo row's comment is
// "<name> undo <time_utc of the catch>", or "<name> undo" when the undone
// catch had no time (made before the GPS gave the date).

// "Jase catch" -> "Jase". False if it isn't a catch comment.
bool parseCatch(const char* comment, char* name, size_t nameLen);
// "Jase undo 2026-11-20T03:12:44Z" -> "Jase", that time. catchUtc is 0 when
// the comment has no time. False if it isn't an undo comment.
bool parseUndo(const char* comment, char* name, size_t nameLen, time_t& catchUtc);

}  // namespace anglers
