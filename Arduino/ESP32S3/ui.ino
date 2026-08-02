// ===========================================================================
//  ui.ino  -  Touchscreen UI for the Freenove ESP32-S3 2.8" Display (FNK0104A)
//  Replaces the web form as the primary way to build a K2 spool tag.
//  The web server in Spool_ID.ino is kept as an optional fallback.
//
//  Display : ILI9341 240x320 on HSPI  (handled by TFT_eSPI User_Setup)
//  Touch   : FT6336U capacitive over I2C  (SDA=16 SCL=15 RST=18 INT=17)
//  Backlight: GPIO45
//  RGB LED : GPIO42 (green/red feedback via built-in neopixelWrite)
//  Speaker : ES8311 codec (see audio.ino) for success/error beeps
// ===========================================================================
#include <Wire.h>
#include <TFT_eSPI.h>
#include "FT6336U.h"
#include "src/UI/materials.h"

// -- onboard WS2812 RGB LED for green=ok / red=fail feedback.
//    Driven with the ESP32 core built-in neopixelWrite() - no extra library.
#define RGB_LED_PIN 42
static void setLed(uint8_t r, uint8_t g, uint8_t b) { neopixelWrite(RGB_LED_PIN, r, g, b); }

// -- touch pins (from Freenove FNK0104A schematic) --------------------------
#define TOUCH_SDA 16
#define TOUCH_SCL 15
#define TOUCH_RST 18
#define TOUCH_INT 17
#define TFT_BL_PIN 45

// If touch feels mirrored/swapped, flip these three to 1 and re-flash.
#define TOUCH_SWAP_XY 0
#define TOUCH_INV_X   0
#define TOUCH_INV_Y   0

static TFT_eSPI tft = TFT_eSPI();
static FT6336U ft6336u(TOUCH_SDA, TOUCH_SCL, TOUCH_RST, TOUCH_INT);

#define SCR_W 240
#define SCR_H 320

// -- theme (RGB565) ----------------------------------------------------------
#define C_BG      0x10A2   // near-black navy
#define C_PANEL   0x2124   // dark panel
#define C_BTN     0x39C7   // button grey
#define C_ACCENT  0x02B5   // K2 blue (#0047AB)
#define C_OK      0x2665   // green
#define C_ERR     0xD9C4   // red
#define C_TEXT    0xFFFF
#define C_MUTED   0x9CD3

// -- screens -----------------------------------------------------------------
enum { S_HOME, S_MAT, S_MAT_ALL, S_COLOR, S_HEX, S_WEIGHT, S_WRITE, S_SETTINGS };
static int gScreen = S_HOME;

// -- current selection -------------------------------------------------------
static int    selMatIdx    = 0;          // index into MATERIALS[] (Generic PLA)
static uint32_t selColorRGB = 0x0000FF;  // blue
static const char* selColorName = "Blue";
static int    selWeightIdx = 0;          // index into WEIGHTS[] (1 KG)
static int    matScroll    = 0;          // scroll offset for the full list
static char   hexBuf[7]    = "";         // custom hex entry buffer

// -- lightweight button registry (rebuilt on every screen draw) --------------
enum { ACT_NONE, ACT_NAV, ACT_PICK_MAT, ACT_PICK_COLOR, ACT_PICK_WEIGHT,
       ACT_ARM_WRITE, ACT_SCROLL, ACT_HEXKEY, ACT_HEXDEL, ACT_HEXCLR, ACT_HEXOK };
struct Btn { int16_t x, y, w, h; uint8_t action; int16_t param; };
static Btn  gBtn[48];
static int  gBtnCount = 0;

static void btnReset() { gBtnCount = 0; }
static void btnAdd(int x, int y, int w, int h, uint8_t action, int param) {
  if (gBtnCount < (int)(sizeof(gBtn) / sizeof(gBtn[0]))) {
    gBtn[gBtnCount++] = { (int16_t)x, (int16_t)y, (int16_t)w, (int16_t)h, action, (int16_t)param };
  }
}
static bool inRect(int x, int y, int bx, int by, int bw, int bh) {
  return x >= bx && x < bx + bw && y >= by && y < by + bh;
}

// -- drawing helpers ---------------------------------------------------------
static uint16_t rgb24to565(uint32_t c) {
  return tft.color565((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF);
}

// Draw a button, register it for hit-testing, return nothing.
// (No default arguments here: Arduino's .ino prototype generator can mishandle
//  them. A 9-arg overload below supplies the default font instead.)
static void drawButton(int x, int y, int w, int h, const char* label,
                       uint16_t fill, uint16_t textColor, uint8_t action, int param,
                       uint8_t font) {
  tft.fillRoundRect(x, y, w, h, 6, fill);
  tft.setTextColor(textColor, fill);
  tft.setTextDatum(MC_DATUM);
  tft.drawString(label, x + w / 2, y + h / 2, font);
  btnAdd(x, y, w, h, action, param);
}
static void drawButton(int x, int y, int w, int h, const char* label,
                       uint16_t fill, uint16_t textColor, uint8_t action, int param) {
  drawButton(x, y, w, h, label, fill, textColor, action, param, 2);
}

static void header(const char* title, bool showBack) {
  tft.fillRect(0, 0, SCR_W, 30, C_ACCENT);
  tft.setTextColor(C_TEXT, C_ACCENT);
  tft.setTextDatum(ML_DATUM);
  tft.drawString(title, showBack ? 44 : 8, 15, 4);
  if (showBack) {
    tft.fillRoundRect(4, 4, 36, 22, 4, C_PANEL);
    tft.setTextColor(C_TEXT, C_PANEL);
    tft.setTextDatum(MC_DATUM);
    tft.drawString("<", 22, 15, 4);
    btnAdd(4, 4, 36, 22, ACT_NAV, S_HOME);
  }
}

// ===========================================================================
//  Screen drawers
// ===========================================================================
static void drawHome() {
  btnReset();
  tft.fillScreen(C_BG);
  header("K2 Spool ID", false);

  // selection summary panel
  tft.fillRoundRect(8, 38, SCR_W - 16, 98, 6, C_PANEL);
  tft.setTextDatum(ML_DATUM);
  tft.setTextColor(C_MUTED, C_PANEL);
  tft.drawString("Material", 16, 54, 2);
  tft.drawString("Color", 16, 84, 2);
  tft.drawString("Weight", 16, 114, 2);
  tft.setTextColor(C_TEXT, C_PANEL);
  tft.setTextDatum(MR_DATUM);
  tft.drawString(MATERIALS[selMatIdx].name, SCR_W - 20, 54, 2);
  tft.drawString(WEIGHTS[selWeightIdx].label, SCR_W - 20, 114, 2);
  // color: swatch + name
  tft.fillRoundRect(SCR_W - 46, 78, 26, 14, 3, rgb24to565(selColorRGB));
  tft.drawRoundRect(SCR_W - 46, 78, 26, 14, 3, C_MUTED);
  tft.drawString(selColorName, SCR_W - 52, 84, 2);

  // big WRITE button
  drawButton(8, 146, SCR_W - 16, 56, "WRITE TAG", C_OK, C_TEXT, ACT_ARM_WRITE, 0, 4);

  // menu grid 2x2
  int bw = (SCR_W - 24) / 2, bh = 44;
  drawButton(8,  212, bw, bh, "Material", C_BTN, C_TEXT, ACT_NAV, S_MAT);
  drawButton(16 + bw, 212, bw, bh, "Color", C_BTN, C_TEXT, ACT_NAV, S_COLOR);
  drawButton(8,  264, bw, bh, "Weight", C_BTN, C_TEXT, ACT_NAV, S_WEIGHT);
  drawButton(16 + bw, 264, bw, bh, "Settings", C_BTN, C_TEXT, ACT_NAV, S_SETTINGS);
}

static void drawMaterial() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Material", true);
  tft.setTextColor(C_MUTED, C_BG);
  tft.setTextDatum(ML_DATUM);
  tft.drawString("Common types", 10, 44, 2);

  int cols = 2, bw = (SCR_W - 24) / cols, bh = 40, gap = 8;
  int y = 56;
  for (int i = 0; i < PRESET_MATERIAL_COUNT; i++) {
    int mi = PRESET_MATERIALS[i];
    int col = i % cols;
    int x = 8 + col * (bw + gap);
    bool sel = (mi == selMatIdx);
    drawButton(x, y, bw, bh, MATERIALS[mi].name, sel ? C_ACCENT : C_BTN, C_TEXT, ACT_PICK_MAT, mi);
    if (col == cols - 1) y += bh + gap;
  }
  // advanced: full list
  drawButton(8, 268, SCR_W - 16, 44, "All materials  >", C_PANEL, C_TEXT, ACT_NAV, S_MAT_ALL);
}

static void drawMaterialAll() {
  btnReset();
  tft.fillScreen(C_BG);
  header("All materials", true);

  const int rows = 6, rh = 34, top = 36;
  if (matScroll < 0) matScroll = 0;
  if (matScroll > MATERIAL_COUNT - rows) matScroll = max(0, MATERIAL_COUNT - rows);

  for (int r = 0; r < rows; r++) {
    int mi = matScroll + r;
    if (mi >= MATERIAL_COUNT) break;
    int y = top + r * (rh + 2);
    bool sel = (mi == selMatIdx);
    tft.fillRoundRect(8, y, SCR_W - 16, rh, 4, sel ? C_ACCENT : C_PANEL);
    tft.setTextColor(C_TEXT, sel ? C_ACCENT : C_PANEL);
    tft.setTextDatum(ML_DATUM);
    tft.drawString(MATERIALS[mi].name, 16, y + rh / 2, 2);
    btnAdd(8, y, SCR_W - 16, rh, ACT_PICK_MAT, mi);
  }
  // scroll controls
  int bw = (SCR_W - 24) / 2;
  drawButton(8, 274, bw, 40, "Up", C_BTN, C_TEXT, ACT_SCROLL, -rows);
  drawButton(16 + bw, 274, bw, 40, "Down", C_BTN, C_TEXT, ACT_SCROLL, rows);
}

static void drawColor() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Color", true);

  int cols = 4, sw = 48, gap = 8;
  int total = cols * sw + (cols - 1) * gap;
  int x0 = (SCR_W - total) / 2, y = 40;
  for (int i = 0; i < COLOR_COUNT; i++) {
    int col = i % cols, row = i / cols;
    int x = x0 + col * (sw + gap);
    int yy = y + row * (sw + gap);
    uint16_t c = rgb24to565(COLORS[i].rgb);
    tft.fillRoundRect(x, yy, sw, sw, 6, c);
    if (COLORS[i].rgb == selColorRGB) tft.drawRoundRect(x - 2, yy - 2, sw + 4, sw + 4, 8, C_TEXT);
    else tft.drawRoundRect(x, yy, sw, sw, 6, C_MUTED);
    btnAdd(x, yy, sw, sw, ACT_PICK_COLOR, i);
  }
  drawButton(8, 268, SCR_W - 16, 44, "Custom hex  >", C_PANEL, C_TEXT, ACT_NAV, S_HEX);
}

static void drawHex() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Custom color", true);

  // preview + current value
  tft.fillRoundRect(8, 36, 60, 34, 6, hexBuf[0] ? rgb24to565(strtoul(hexBuf, NULL, 16)) : C_PANEL);
  tft.drawRoundRect(8, 36, 60, 34, 6, C_MUTED);
  tft.setTextColor(C_TEXT, C_BG);
  tft.setTextDatum(ML_DATUM);
  char shown[10];
  snprintf(shown, sizeof(shown), "#%s", hexBuf);
  tft.drawString(shown, 78, 53, 4);

  const char* keys = "0123456789ABCDEF";
  int cols = 4, bw = 52, bh = 36, gap = 6;
  int total = cols * bw + (cols - 1) * gap;
  int x0 = (SCR_W - total) / 2, y0 = 80;
  for (int i = 0; i < 16; i++) {
    int col = i % cols, row = i / cols;
    int x = x0 + col * (bw + gap);
    int y = y0 + row * (bh + gap);
    char lbl[2] = { keys[i], 0 };
    drawButton(x, y, bw, bh, lbl, C_BTN, C_TEXT, ACT_HEXKEY, i, 4);
  }
  int bw3 = (SCR_W - 32) / 3;
  drawButton(8, 274, bw3, 40, "Del", C_PANEL, C_TEXT, ACT_HEXDEL, 0);
  drawButton(16 + bw3, 274, bw3, 40, "Clear", C_PANEL, C_TEXT, ACT_HEXCLR, 0);
  drawButton(24 + 2 * bw3, 274, bw3, 40, "OK", C_OK, C_TEXT, ACT_HEXOK, 0);
}

static void drawWeight() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Weight", true);
  int y = 48, bh = 40, gap = 8;
  for (int i = 0; i < WEIGHT_COUNT; i++) {
    bool sel = (i == selWeightIdx);
    drawButton(8, y, SCR_W - 16, bh, WEIGHTS[i].label, sel ? C_ACCENT : C_BTN, C_TEXT, ACT_PICK_WEIGHT, i);
    y += bh + gap;
  }
}

static void drawSettings() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Settings", true);
  tft.setTextDatum(ML_DATUM);
  tft.setTextColor(C_MUTED, C_BG);
  tft.drawString("Access Point", 12, 48, 2);
  tft.drawString("AP IP", 12, 96, 2);
  tft.drawString("Wi-Fi", 12, 144, 2);
  tft.drawString("LAN IP", 12, 192, 2);

  tft.setTextColor(C_TEXT, C_BG);
  tft.drawString(AP_SSID, 12, 68, 2);
  tft.drawString(WiFi.softAPIP().toString(), 12, 116, 2);
  bool sta = (WiFi.status() == WL_CONNECTED);
  tft.setTextColor(sta ? C_OK : C_MUTED, C_BG);
  tft.drawString(sta ? (WIFI_SSID + " (connected)") : String("not connected"), 12, 164, 2);
  tft.setTextColor(C_TEXT, C_BG);
  tft.drawString(sta ? WiFi.localIP().toString() : String("-"), 12, 212, 2);

  tft.setTextColor(C_MUTED, C_BG);
  tft.drawString("Open the AP IP in a browser for the", 12, 250, 2);
  tft.drawString("full web tool (config, DB, firmware).", 12, 268, 2);
}

// ----- Write screen: waits for a card and reports the result ----------------
static uint32_t writeHoldUntil = 0;   // while >now, we are showing a result
static bool     writeArmed     = false;

static void drawWritePrompt() {
  btnReset();
  tft.fillScreen(C_BG);
  header("Write tag", true);
  tft.setTextDatum(MC_DATUM);
  tft.setTextColor(C_TEXT, C_BG);
  tft.drawString("Tap a MIFARE card", SCR_W / 2, 120, 4);
  tft.setTextColor(C_MUTED, C_BG);
  tft.drawString("on the RFID reader", SCR_W / 2, 150, 2);
  // show what will be written
  tft.setTextColor(C_TEXT, C_BG);
  tft.drawString(MATERIALS[selMatIdx].name, SCR_W / 2, 196, 2);
  tft.fillRoundRect(SCR_W / 2 - 40, 214, 80, 16, 3, rgb24to565(selColorRGB));
  tft.setTextColor(C_MUTED, C_BG);
  tft.drawString(WEIGHTS[selWeightIdx].label, SCR_W / 2, 246, 2);
  drawButton(8, 268, SCR_W - 16, 44, "Cancel", C_BTN, C_TEXT, ACT_NAV, S_HOME);
}

static void showWriteResult(int r) {
  uint16_t bg = (r == RFID_OK) ? C_OK : C_ERR;
  const char* msg = "Error";
  if (r == RFID_OK)              msg = "SUCCESS";
  else if (r == RFID_WRONG_TYPE) msg = "Wrong tag type";
  else if (r == RFID_AUTH_FAIL)  msg = "Auth failed";
  else if (r == RFID_WRITE_FAIL) msg = "Write failed";
  tft.fillScreen(bg);
  tft.setTextColor(C_TEXT, bg);
  tft.setTextDatum(MC_DATUM);
  tft.drawString(msg, SCR_W / 2, SCR_H / 2 - 16, 4);
  if (r == RFID_OK)
    tft.drawString(MATERIALS[selMatIdx].name, SCR_W / 2, SCR_H / 2 + 16, 2);
  else
    tft.drawString("Try again", SCR_W / 2, SCR_H / 2 + 16, 2);
  // LED + beep feedback
  if (r == RFID_OK) { setLed(0, 40, 0); beepOk(); }
  else              { setLed(40, 0, 0); beepFail(); }
  writeHoldUntil = millis() + 2200;
}

static void serviceWrite() {
  if (millis() < writeHoldUntil) return;      // still showing a result banner
  if (!writeArmed) {                            // just finished showing result
    drawWritePrompt();
    writeArmed = true;
    setLed(0, 0, 0);                            // LED off, ready for next tap
    return;
  }
  // Push the latest selection into spoolData before each attempt.
  int r = writeSpoolToCard();
  if (r != RFID_IDLE) {
    showWriteResult(r);
    writeArmed = false;   // re-draw prompt after the hold period
  }
}

// Parse a decoded 48-char spool string and load it into the current selection.
// Layout (from setSpoolData): "AB124" + vendor(4) + "A2" + "1"+matId(5) +
// "0"+RRGGBB(6) + len(4) + serial/reserve. Returns false if it isn't our format.
static bool applySpoolString(const String &s) {
  if (s.length() < 28) return false;
  if (s.substring(0, 5) != "AB124") return false;   // not a K2 spool tag

  // material: 5-digit id at [12,17)
  String matId = s.substring(12, 17);
  for (int i = 0; i < MATERIAL_COUNT; i++) {
    if (matId == MATERIALS[i].id) { selMatIdx = i; break; }
  }
  // colour: RRGGBB at [18,24)
  String colHex = s.substring(18, 24);
  selColorRGB  = strtoul(colHex.c_str(), NULL, 16);
  selColorName = "From tag";
  // weight: length code at [24,28)
  String len = s.substring(24, 28);
  for (int i = 0; i < WEIGHT_COUNT; i++) {
    if (len == WEIGHTS[i].len) { selWeightIdx = i; break; }
  }
  return true;
}

// ----- Proximity read: present a tag on ANY screen (except S_WRITE) to load
// its material/colour/weight into the current selection. Runs every loop;
// readSpoolFromCard() returns fast when no card is present. One action per
// placement (the card is halted after each read; debounce guards re-reads).
static uint32_t lastPingMs = 0;
static void rfidPing() {
  String tagData;
  int r = readSpoolFromCard(tagData);
  if (r == RFID_IDLE) return;                   // no card near the reader
  if (millis() - lastPingMs < 700) return;      // ignore repeats of same tap
  lastPingMs = millis();

  if (r == RFID_OK && applySpoolString(tagData)) {
    setLed(0, 0, 40);                            // blue = loaded ok
    beepDetect();
    setLed(0, 0, 0);
    gotoScreen(S_HOME);                          // show the loaded selection
  } else {
    setLed(40, 0, 0);                            // red = couldn't read/decode
    beepFail();
    setLed(0, 0, 0);
  }
}

// ===========================================================================
//  Navigation + tap dispatch
// ===========================================================================
static void gotoScreen(int s) {
  gScreen = s;
  switch (s) {
    case S_HOME:     drawHome();        break;
    case S_MAT:      drawMaterial();    break;
    case S_MAT_ALL:  drawMaterialAll(); break;
    case S_COLOR:    drawColor();       break;
    case S_HEX:      drawHex();         break;
    case S_WEIGHT:   drawWeight();      break;
    case S_SETTINGS: drawSettings();    break;
    case S_WRITE: {
      // arm the reader and commit the current selection to spoolData.
      // Color must be exactly 6 uppercase hex chars (zero-padded), like the web form.
      char colHex[7];
      snprintf(colHex, sizeof(colHex), "%06X", (unsigned)(selColorRGB & 0xFFFFFF));
      setSpoolData(String(MATERIALS[selMatIdx].id),
                   String(colHex),
                   String(WEIGHTS[selWeightIdx].label));
      writeArmed = true;
      writeHoldUntil = 0;
      drawWritePrompt();
      break;
    }
  }
}

static void handleTap(int tx, int ty) {
  for (int i = 0; i < gBtnCount; i++) {
    if (!inRect(tx, ty, gBtn[i].x, gBtn[i].y, gBtn[i].w, gBtn[i].h)) continue;
    Btn b = gBtn[i];
    switch (b.action) {
      case ACT_NAV:
        gotoScreen(b.param);
        return;
      case ACT_ARM_WRITE:
        gotoScreen(S_WRITE);
        return;
      case ACT_PICK_MAT:
        selMatIdx = b.param;
        gotoScreen(S_HOME);
        return;
      case ACT_PICK_COLOR:
        selColorRGB  = COLORS[b.param].rgb;
        selColorName = COLORS[b.param].name;
        gotoScreen(S_HOME);
        return;
      case ACT_PICK_WEIGHT:
        selWeightIdx = b.param;
        gotoScreen(S_HOME);
        return;
      case ACT_SCROLL:
        matScroll += b.param;
        drawMaterialAll();
        return;
      case ACT_HEXKEY: {
        int len = strlen(hexBuf);
        if (len < 6) { hexBuf[len] = "0123456789ABCDEF"[b.param]; hexBuf[len + 1] = 0; drawHex(); }
        return;
      }
      case ACT_HEXDEL: {
        int len = strlen(hexBuf);
        if (len > 0) { hexBuf[len - 1] = 0; drawHex(); }
        return;
      }
      case ACT_HEXCLR:
        hexBuf[0] = 0; drawHex();
        return;
      case ACT_HEXOK:
        if (strlen(hexBuf) == 6) {
          selColorRGB  = strtoul(hexBuf, NULL, 16);
          selColorName = "Custom";
          gotoScreen(S_HOME);
        }
        return;
    }
  }
}

// ===========================================================================
//  Touch input (edge-triggered, debounced)
// ===========================================================================
static bool     touchDown    = false;
static uint32_t lastTapMs    = 0;

static bool readTouch(int* ox, int* oy) {
  FT6336U_TouchPointType tp = ft6336u.scan();
  if (tp.touch_count == 0) return false;
  int x = tp.tp[0].x;
  int y = tp.tp[0].y;
#if TOUCH_SWAP_XY
  int t = x; x = y; y = t;
#endif
#if TOUCH_INV_X
  x = SCR_W - 1 - x;
#endif
#if TOUCH_INV_Y
  y = SCR_H - 1 - y;
#endif
  if (x < 0) x = 0; if (x >= SCR_W) x = SCR_W - 1;
  if (y < 0) y = 0; if (y >= SCR_H) y = SCR_H - 1;
  *ox = x; *oy = y;
  return true;
}

// ===========================================================================
//  Public entry points (called from Spool_ID.ino)
// ===========================================================================
void uiInit() {
  pinMode(TFT_BL_PIN, OUTPUT);
  digitalWrite(TFT_BL_PIN, HIGH);       // backlight on
  tft.init();
  tft.setRotation(0);                   // 240x320 portrait
  tft.fillScreen(C_BG);

  Wire.begin(TOUCH_SDA, TOUCH_SCL);
  ft6336u.begin();

  setLed(0, 0, 0);   // RGB LED off

  drawHome();
}

void uiTask() {
  int x, y;
  bool down = readTouch(&x, &y);
  if (down && !touchDown && (millis() - lastTapMs) > 180) {
    touchDown = true;
    lastTapMs = millis();
    handleTap(x, y);
  } else if (!down) {
    touchDown = false;
  }

  if (gScreen == S_WRITE) serviceWrite();
  else                    rfidPing();   // beep when a tag is presented elsewhere
}
