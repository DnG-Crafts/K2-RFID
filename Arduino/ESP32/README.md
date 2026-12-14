# ESP32

Default access point

```
SSID:    K2_RFID
PASS:    password
Web URL: http://10.1.0.1 or http://k2.local
```


## Wiring

The ESP32 writer supports one RC522 or Elechouse PN532 V3 reader over SPI. These pin assignments apply to a classic ESP32 DevKit. For other ESP32 variants, check the board's hardware SPI pins.

| ESP32 DevKit | RC522 | Elechouse PN532 V3 |
|---|---|---|
| 3V3 | 3.3V | VCC |
| GND | GND | GND |
| GPIO18 | SCK | SCK |
| GPIO19 | MISO | MISO |
| GPIO23 | MOSI | MOSI |
| GPIO5 | SDA / SS | SS |
| GPIO21 | RST | Leave disconnected |

Leave both readers' **IRQ** pins and the PN532's **RSTO** pin disconnected. The [original RC522 pin diagram](pins.jpg) also shows the optional buzzer connection.

For the PN532 V3, unplug the ESP32 and set **switch 1 OFF** and **switch 2 ON**. Solder the supplied male header to the main SPI row. Use six 2.54 mm female-to-female Dupont jumpers when both boards have male headers. [Elechouse V3 manual](https://www.elechouse.com/elechouse/images/product/PN532_module_V3/PN532_%20Manual_V3.pdf#page=3)

## Build and flash

Open [Spool_ID.ino](Spool_ID/Spool_ID.ino) and select **ESP32 Dev Module** for a classic DevKit.

- **RC522** uses the default build and the driver included in the repository.
- **PN532 V3** uses `-DSPOOL_RFID_PN532` in the C++ build flags. In Arduino IDE, add `#define SPOOL_RFID_PN532` before the includes in the sketch. Install the `PN532` and `PN532_SPI` folders from the Elechouse library. On Arduino ESP32 core 2.0.17, add `#include <Arduino.h>` above `#include <SPI.h>` in the library's `PN532_SPI.h` so it can resolve Arduino's `boolean` type. [Elechouse PN532 library](https://github.com/elechouse/PN532)

After flashing the build for your reader, open the writer page. Place one MIFARE Classic sticker on the reader and click **Write Tag**. The page reports the verified RGB value or a write error. See the [catalog guide](ColorPresets.md) for material and color preset setup.
