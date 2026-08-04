# K2 Spool ID — Touchscreen (CYD) build

This is the original **K2-RFID `Spool_ID`** sketch converted to run on a
**Freenove ESP32-S3 2.8″ Display (FNK0104A — ILI9341 + FT6336U capacitive touch)**.

You now build and write a spool tag **directly on the touchscreen**: pick a
material, a color and a weight, tap **WRITE TAG**, then present a MIFARE Classic
card to the RFID reader. The original **Wi-Fi + web interface is kept as an
optional fallback** (open the AP IP in a browser for config / material-DB /
firmware update).

---

## 1. Hardware wiring

The display, backlight and capacitive touch are already on the board. You only
have to wire the **MFRC522 RFID reader**. This board has no raw GPIO header —
just labelled 4-pin ports. Two of them are used:

- **I/O pin port** — pins labelled `IO2  IO3  IO14  IO21` → the 4 SPI signals.
- **I²C port** — pins labelled `3.3V  GND  SCL  SDA` → power + ground only
  (SCL/SDA are left unconnected; that bus is shared with the touch panel).

The MFRC522 gets its **own SPI bus** (the display uses a separate one), so there
is no conflict. **Power the MFRC522 from 3.3V — never 5V.**

| MFRC522 pin | Connect to | Port |
|-------------|------------|------|
| `SCK`       | **IO14**   | I/O pin port |
| `MOSI`      | **IO21**   | I/O pin port |
| `MISO`      | **IO2**    | I/O pin port |
| `SDA`/`SS`  | **IO3**    | I/O pin port |
| `3.3V`      | **3.3V**   | I²C port |
| `RST`       | **3.3V**   | I²C port (tied high → firmware uses soft-reset) |
| `GND`       | **GND**    | I²C port |
| `IRQ`       | —          | leave unconnected |

So: the included **4-pin cable on the I/O port** carries SCK/MOSI/MISO/SS, and a
second **4-pin cable on the I²C port** supplies 3.3V and GND (its SCL/SDA wires
go nowhere). Tie the reader's `RST` to the same 3.3V. These four GPIOs
(2, 3, 14, 21) are confirmed from the board's silkscreen and the Freenove 2.8″
schematic. (GPIO2/3 also double as microSD D2/D3, unused here.)

Pin assignments live at the top of [`Spool_ID.ino`](Spool_ID.ino):

```c
#define RFID_SCK  14
#define RFID_MISO 2
#define RFID_MOSI 21
#define RFID_SS   3
```

---

## 2. Arduino IDE / board setup

**Board:** install **esp32 by Espressif** (Boards Manager) and select
**"ESP32S3 Dev Module"**.

Recommended Tools settings for this module (ESP32-S3-WROOM-1 N16R8):

- **Flash Size:** 16MB (128Mb)
- **PSRAM:** OPI PSRAM
- **Partition Scheme:** 16M Flash (3MB APP / 9.9MB FATFS) — or any scheme with
  ≥3 MB app space
- **USB CDC On Boot:** Enabled (so the Serial monitor works over USB-C)

---

## 3. Libraries to install

| Library | Where from |
|---------|------------|
| **TFT_eSPI** (by Bodmer) | Library Manager |
| **FT6336U** (Freenove) | bundled zip — see below |

MFRC522, AES and the ES8311 audio-codec driver are already included in this
project under `src/`. The RGB LED (built-in `neopixelWrite()`) and the speaker
(`ESP_I2S`) use libraries that ship **inside the ESP32 core** — nothing extra to
install.

### Install the Freenove FT6336U library
From the Freenove board package
(`Freenove_ESP32_S3_Display → Libraries/FNK0104AB/FT6336U_v1.0.2.zip`):
**Sketch → Include Library → Add .ZIP Library…** and pick that zip.

### Configure TFT_eSPI for this display  ← important
TFT_eSPI is configured by a header inside the library, not by the sketch. Two
options:

**Option A (simplest):** open the TFT_eSPI library folder
(`Documents/Arduino/libraries/TFT_eSPI/`) and edit **`User_Setup_Select.h`**:
comment out the default `#include <User_Setup.h>` line and instead point it at
this board's setup. The exact setup this project targets is bundled here for
reference:
[`src/UI/TFT_eSPI_Setup_FNK0104AB.h`](src/UI/TFT_eSPI_Setup_FNK0104AB.h)

Copy that file into the TFT_eSPI library folder and add, in
`User_Setup_Select.h`:
```c
//#include <User_Setup.h>            // <-- comment this out
#include <TFT_eSPI_Setup_FNK0104AB.h>  // <-- this board
```

**Option B:** use Freenove's own `TFT_eSPI_Setups` package (their
`Libraries/FNK0104AB/TFT_eSPI_Setups_v1.3.zip`) and select
`FNK0104AB_2.8_240x320_ILI9341` in its `User_Setup_Select.h`. Identical result.

The key pins that setup defines (for reference): display on HSPI —
`SCLK 12, MOSI 11, MISO 13, CS 10, DC 46, RST -1, backlight 45`,
driver `ILI9341_2_DRIVER`, 240×320.

---

## 4. Build & flash

1. Open `Spool_ID.ino` in the Arduino IDE.
2. Confirm the board/settings from step 2 and libraries from step 3.
3. Upload. On boot you should see the **K2 Spool ID** home screen.
4. The first flash also creates `config.ini` / `spool.ini` in LittleFS
   automatically (same as the original).

---

## 5. Using it

- **Home** shows the current Material / Color / Weight and a big **WRITE TAG**
  button.
- **Material** → quick grid of common types, plus **All materials ▸** for the
  full 40-entry list from the Creality database (scroll with Up/Down).
- **Color** → preset swatches, plus **Custom hex ▸** for an exact `RRGGBB`.
- **Weight** → 1 KG / 750 G / 600 G / 500 G / 250 G.
- **WRITE TAG** → arms the reader; present a MIFARE Classic card. On success:
  green banner, **green LED, a rising two-tone beep**. On failure: red banner,
  **red LED, a low double-buzz** (wrong tag type / auth failed).
- **Settings** → shows the AP name and IP. Browse to that IP for the original
  web tool (Wi-Fi config, material-database upload, firmware update).

Plug the **included speaker into the speaker port** to hear the beeps. No wiring
or config needed — the beeps and RGB LED work automatically.

The tag bytes written are **identical** to what the web form produced — the
`setSpoolData()` builder is shared by both paths.

---

## 6. Tuning / troubleshooting

All in [`ui.ino`](ui.ino):

- **Touch feels mirrored or axes swapped?** Flip these near the top of `ui.ino`
  and re-flash:
  ```c
  #define TOUCH_SWAP_XY 0
  #define TOUCH_INV_X   0
  #define TOUCH_INV_Y   0
  ```
- **Nothing on screen / white screen?** The TFT_eSPI setup isn't selected —
  re-check step 3. **Backlight** is GPIO 45 (driven HIGH in `uiInit()`).
- **RFID never writes:** re-check the wiring in step 1, and that the reader is
  on **3.3V** (never 5V). `RST` must go to 3.3V for the soft-reset path.

Audio (all in [`audio.ino`](audio.ino), best-effort — a codec that won't start
just means no beep, the device still works):

- **No beep?** Make sure the included **speaker is plugged into the speaker
  port**. Beeps are generated by the ES8311 codec, not a buzzer.
- **Still silent?** The amp-enable pin (GPIO1) is driven **LOW** to enable, per
  Freenove's example. If your unit is the opposite, flip that line in
  `audioInit()` to `HIGH`.
- **Beep pitch/speed sounds off?** That's an MCLK-multiple mismatch — change
  `EXAMPLE_MCLK_MULTIPLE` in [`src/Audio/es8311.h`](src/Audio/es8311.h) between
  `256` and `384`.
- **Too loud / too quiet?** Adjust the amplitude arguments in `beepOk()` /
  `beepFail()`, or `EXAMPLE_VOICE_VOLUME` in `es8311.h`.


## 7. STL Case
/STL/
TOP.stl - Top Cover
BASE.stl - Bottom to house RC552, ESP32S3 and SPEAKER
BASE_ONOFFSW.stl - Bottom to house RC552, ESP23S3, Speaker and 1000MAH Battery with hole for 12mm switch.

1 - ESP32-S3 (FNK0104 Model) this model has touch and battery maint circuitry.
4 - M3x4x4 heat inserts
4 - M3x4 hext bolts
1 - 12mm latching switch
1 - 1000mah Lipo Battery

---

## What changed vs. the original

- `loop()` no longer auto-writes every card; the RFID write is now
  `writeSpoolToCard()` returning a status code, driven by the on-screen
  **Write** flow.
- `handleSpoolData()`'s tag-building logic moved into shared `setSpoolData()`.
- Old buzzer (GPIO 27) replaced with on-screen + RGB-LED + **speaker beeps** via
  the onboard ES8311 codec.
- Added `ui.ino` (touchscreen UI), `audio.ino` (beep feedback), `src/UI/`
  (embedded material/color/weight tables + the TFT_eSPI setup) and `src/Audio/`
  (vendored ES8311 driver, patched to fail gracefully and to use Arduino `Wire`).
- Web server, AP, config, material-DB and OTA firmware update are all unchanged
  and still available.
