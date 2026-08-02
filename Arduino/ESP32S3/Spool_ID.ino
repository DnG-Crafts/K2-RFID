#include <FS.h>
#include <SPI.h>
#include <WiFi.h>
#include <ESPmDNS.h>
#include <WebServer.h>
#include <Update.h>
#include <LittleFS.h>
#include "src/includes.h"

// ---------------------------------------------------------------------------
//  Board: Freenove ESP32-S3 2.8" Display (FNK0104A, ILI9341 + FT6336U touch)
//  See README_CYD.md for wiring and library setup.
// ---------------------------------------------------------------------------
//  The TFT display uses HSPI (handled internally by TFT_eSPI). The MFRC522 RFID
//  reader gets its OWN bus on the global Arduino SPI object (FSPI). All four SPI
//  signals come from the board's 4-pin "I/O pin port" (IO2/IO3/IO14/IO21). The
//  reader's power (3V3 + GND) and its RST line come from the "I2C port" (which
//  provides 3.3V + GND). RST is tied to 3V3 -> soft reset only. See README_CYD.md.
#define RFID_SCK 14   // MFRC522 SCK   <- I/O pin port: IO14
#define RFID_MISO 2   // MFRC522 MISO  <- I/O pin port: IO2
#define RFID_MOSI 21  // MFRC522 MOSI  <- I/O pin port: IO21
#define RFID_SS 3     // MFRC522 SS/CS <- I/O pin port: IO3
// (MFRC522 3V3 + RST -> I2C port 3.3V ; MFRC522 GND -> I2C port GND)

MFRC522 mfrc522(RFID_SS, MFRC522::UNUSED_PIN);  // soft-reset (RST tied high)
MFRC522::MIFARE_Key key;
MFRC522::MIFARE_Key ekey;
WebServer webServer(80);
AES aes;
File upFile;
String upMsg;
MD5Builder md5;

// Result codes returned by writeSpoolToCard()
enum { RFID_IDLE = 0,
       RFID_OK = 1,
       RFID_WRONG_TYPE = 2,
       RFID_AUTH_FAIL = 3,
       RFID_WRITE_FAIL = 4 };

IPAddress Server_IP(10, 1, 0, 1);
IPAddress Subnet_Mask(255, 255, 255, 0);
String spoolData = "AB1240276A210100100000FF016500000100000000000000";
String AP_SSID = "K2_RFID";
String AP_PASS = "password";
String WIFI_SSID = "";
String WIFI_PASS = "";
String WIFI_HOSTNAME = "k2.local";
String PRINTER_HOSTNAME = "";
bool encrypted = false;


void setup() {
  Serial.begin(115200);
  LittleFS.begin(true);
  loadConfig();

  // Bring up the touchscreen UI first so the user sees something immediately.
  uiInit();

  // RFID reader on its own SPI bus (FSPI) via the free expansion-header pins.
  SPI.begin(RFID_SCK, RFID_MISO, RFID_MOSI, RFID_SS);
  mfrc522.PCD_Init();
  key = { 255, 255, 255, 255, 255, 255 };

  // Diagnostic: dump the reader firmware version over USB serial. A value of
  // 0x00 or 0xFF means the MFRC522 is NOT communicating (check wiring/3.3V);
  // 0x91/0x92 (or similar) means SPI is working.
  byte ver = mfrc522.PCD_ReadRegister(MFRC522::VersionReg);
  Serial.print("MFRC522 VersionReg = 0x");
  Serial.println(ver, HEX);
  if (ver == 0x00 || ver == 0xFF)
    Serial.println("  -> reader NOT responding: check SCK/MOSI/MISO/SS wiring and 3.3V/RST");
  mfrc522.PCD_DumpVersionToSerial();

  // Speaker/codec for beep feedback (best-effort; silent if it fails to init).
  audioInit();

  if (AP_SSID == "" || AP_PASS == "") {
    AP_SSID = "K2_RFID";
    AP_PASS = "password";
  }
  WiFi.softAPConfig(Server_IP, Server_IP, Subnet_Mask);
  WiFi.softAP(AP_SSID.c_str(), AP_PASS.c_str());
  WiFi.softAPConfig(Server_IP, Server_IP, Subnet_Mask);

  if (WIFI_SSID != "" && WIFI_PASS != "") {
    WiFi.setAutoReconnect(true);
    WiFi.hostname(WIFI_HOSTNAME);
    WiFi.begin(WIFI_SSID.c_str(), WIFI_PASS.c_str());
    if (WiFi.waitForConnectResult() == WL_CONNECTED) {
      IPAddress LAN_IP = WiFi.localIP();
    }
  }
  if (WIFI_HOSTNAME != "") {
    String mdnsHost = WIFI_HOSTNAME;
    mdnsHost.replace(".local", "");
    MDNS.begin(mdnsHost.c_str());
  }

  webServer.on("/config", HTTP_GET, handleConfig);
  webServer.on("/index.html", HTTP_GET, handleIndex);
  webServer.on("/", HTTP_GET, handleIndex);
  webServer.on("/material_database.json", HTTP_GET, handleDb);
  webServer.on("/config", HTTP_POST, handleConfigP);
  webServer.on("/spooldata", HTTP_POST, handleSpoolData);
  webServer.on(
    "/update.html", HTTP_POST, []() {
      webServer.send(200, "text/plain", upMsg);
      delay(1000);
      ESP.restart();
    },
    []() {
      handleFwUpdate();
    });
  webServer.on(
    "/updatedb.html", HTTP_POST, []() {
      webServer.send(200, "text/plain", upMsg);
      delay(1000);
      ESP.restart();
    },
    []() {
      handleDbUpdate();
    });
  webServer.onNotFound(handle404);
  webServer.begin();
}


void loop() {
  webServer.handleClient();  // web interface kept as optional fallback
  uiTask();                  // touchscreen UI drives everything
}

// Attempt to write the current spoolData to a MIFARE Classic card, if one is
// present on the reader. Returns immediately with RFID_IDLE when no card is
// present, so it is safe to poll every loop. Only writes when armed by the UI.
int writeSpoolToCard() {
  if (!mfrc522.PICC_IsNewCardPresent())
    return RFID_IDLE;

  if (!mfrc522.PICC_ReadCardSerial())
    return RFID_IDLE;

  encrypted = false;

  MFRC522::PICC_Type piccType = mfrc522.PICC_GetType(mfrc522.uid.sak);
  if (piccType != MFRC522::PICC_TYPE_MIFARE_MINI && piccType != MFRC522::PICC_TYPE_MIFARE_1K && piccType != MFRC522::PICC_TYPE_MIFARE_4K) {
    return RFID_WRONG_TYPE;
  }

  createKey();

  MFRC522::StatusCode status;
  status = (MFRC522::StatusCode)mfrc522.PCD_Authenticate(MFRC522::PICC_CMD_MF_AUTH_KEY_A, 7, &key, &(mfrc522.uid));
  if (status != MFRC522::STATUS_OK) {
    if (!mfrc522.PICC_IsNewCardPresent())
      return RFID_IDLE;
    if (!mfrc522.PICC_ReadCardSerial())
      return RFID_IDLE;
    status = (MFRC522::StatusCode)mfrc522.PCD_Authenticate(MFRC522::PICC_CMD_MF_AUTH_KEY_A, 7, &ekey, &(mfrc522.uid));
    if (status != MFRC522::STATUS_OK) {
      return RFID_AUTH_FAIL;
    }
    encrypted = true;
  }

  byte blockData[17];
  byte encData[16];
  int blockID = 4;
  for (int i = 0; i < spoolData.length(); i += 16) {
    spoolData.substring(i, i + 16).getBytes(blockData, 17);
    if (blockID >= 4 && blockID < 7) {
      aes.encrypt(1, blockData, encData);
      mfrc522.MIFARE_Write(blockID, encData, 16);
    }
    blockID++;
  }

  if (!encrypted) {
    byte buffer[18];
    byte byteCount = sizeof(buffer);
    byte block = 7;
    status = mfrc522.MIFARE_Read(block, buffer, &byteCount);
    int y = 0;
    for (int i = 10; i < 16; i++) {
      buffer[i] = ekey.keyByte[y];
      y++;
    }
    for (int i = 0; i < 6; i++) {
      buffer[i] = ekey.keyByte[i];
    }
    mfrc522.MIFARE_Write(7, buffer, 16);
  }

  mfrc522.PICC_HaltA();
  mfrc522.PCD_StopCrypto1();
  return RFID_OK;
}

// Read an existing spool tag and hand back the decoded 48-char data string.
// Self-contained (does its own presence/serial checks) so it is safe to poll
// every loop: returns RFID_IDLE immediately when no card is present. On success
// `out` holds the decrypted ASCII spool data (same format setSpoolData builds).
int readSpoolFromCard(String &out) {
  if (!mfrc522.PICC_IsNewCardPresent())
    return RFID_IDLE;
  if (!mfrc522.PICC_ReadCardSerial())
    return RFID_IDLE;

  MFRC522::PICC_Type piccType = mfrc522.PICC_GetType(mfrc522.uid.sak);
  if (piccType != MFRC522::PICC_TYPE_MIFARE_MINI && piccType != MFRC522::PICC_TYPE_MIFARE_1K && piccType != MFRC522::PICC_TYPE_MIFARE_4K) {
    mfrc522.PICC_HaltA();
    return RFID_WRONG_TYPE;
  }

  createKey();  // fills ekey (UID-derived) for encrypted tags

  // Authenticate sector 1 (blocks 4-7). Try the default key first, then the
  // UID-derived key, exactly like writeSpoolToCard().
  MFRC522::StatusCode status;
  status = (MFRC522::StatusCode)mfrc522.PCD_Authenticate(MFRC522::PICC_CMD_MF_AUTH_KEY_A, 7, &key, &(mfrc522.uid));
  if (status != MFRC522::STATUS_OK) {
    if (!mfrc522.PICC_IsNewCardPresent())
      return RFID_IDLE;
    if (!mfrc522.PICC_ReadCardSerial())
      return RFID_IDLE;
    status = (MFRC522::StatusCode)mfrc522.PCD_Authenticate(MFRC522::PICC_CMD_MF_AUTH_KEY_A, 7, &ekey, &(mfrc522.uid));
    if (status != MFRC522::STATUS_OK) {
      mfrc522.PICC_HaltA();
      mfrc522.PCD_StopCrypto1();
      return RFID_AUTH_FAIL;
    }
  }

  // Blocks 4,5,6 hold the (AES-encrypted) 48 bytes of spool data.
  String data = "";
  for (int block = 4; block < 7; block++) {
    byte buffer[18];
    byte byteCount = sizeof(buffer);
    if (mfrc522.MIFARE_Read(block, buffer, &byteCount) != MFRC522::STATUS_OK) {
      mfrc522.PICC_HaltA();
      mfrc522.PCD_StopCrypto1();
      return RFID_WRITE_FAIL;   // read failure (reuse the generic error code)
    }
    byte plain[16];
    aes.decrypt(1, buffer, plain);   // keytype 1: same key used when writing
    for (int i = 0; i < 16; i++) {
      data += (char)plain[i];
    }
  }

  mfrc522.PICC_HaltA();
  mfrc522.PCD_StopCrypto1();
  out = data;
  return RFID_OK;
}

void createKey() {
  int x = 0;
  byte uid[16];
  byte bufOut[16];
  for (int i = 0; i < 16; i++) {
    if (x >= 4)
      x = 0;
    uid[i] = mfrc522.uid.uidByte[x];
    x++;
  }
  aes.encrypt(0, uid, bufOut);
  for (int i = 0; i < 6; i++) {
    ekey.keyByte[i] = bufOut[i];
  }
}

void handleIndex() {
  webServer.send_P(200, "text/html", indexData);
}

void handle404() {
  webServer.send(404, "text/plain", "Not Found");
}

void handleConfig() {
  String htmStr = AP_SSID + "|-|" + WIFI_SSID + "|-|" + WIFI_HOSTNAME + "|-|" + PRINTER_HOSTNAME;
  webServer.setContentLength(htmStr.length());
  webServer.send(200, "text/plain", htmStr);
}

void handleConfigP() {
  if (webServer.hasArg("ap_ssid") && webServer.hasArg("ap_pass") && webServer.hasArg("wifi_ssid") && webServer.hasArg("wifi_pass") && webServer.hasArg("wifi_host") && webServer.hasArg("printer_host")) {
    AP_SSID = webServer.arg("ap_ssid");
    if (!webServer.arg("ap_pass").equals("********")) {
      AP_PASS = webServer.arg("ap_pass");
    }
    WIFI_SSID = webServer.arg("wifi_ssid");
    if (!webServer.arg("wifi_pass").equals("********")) {
      WIFI_PASS = webServer.arg("wifi_pass");
    }
    WIFI_HOSTNAME = webServer.arg("wifi_host");
    PRINTER_HOSTNAME = webServer.arg("printer_host");
    File file = LittleFS.open("/config.ini", "w");
    if (file) {
      file.print("\r\nAP_SSID=" + AP_SSID + "\r\nAP_PASS=" + AP_PASS + "\r\nWIFI_SSID=" + WIFI_SSID + "\r\nWIFI_PASS=" + WIFI_PASS + "\r\nWIFI_HOST=" + WIFI_HOSTNAME + "\r\nPRINTER_HOST=" + PRINTER_HOSTNAME + "\r\n");
      file.close();
    }
    String htmStr = "OK";
    webServer.setContentLength(htmStr.length());
    webServer.send(200, "text/plain", htmStr);
    delay(1000);
    ESP.restart();
  } else {
    webServer.send(417, "text/plain", "Expectation Failed");
  }
}

void handleDb() {
  File dataFile = LittleFS.open("/matdb.gz", "r");
  if (!dataFile) {
    webServer.sendHeader("Content-Encoding", "gzip");
    webServer.send_P(200, "application/json", material_database, sizeof(material_database));
  } else {
    webServer.streamFile(dataFile, "application/json");
    dataFile.close();
  }
}

void handleDbUpdate() {
  upMsg = "";
  if (webServer.uri() != "/updatedb.html") {
    upMsg = "Error";
    return;
  }
  HTTPUpload &upload = webServer.upload();
  if (upload.filename != "material_database.json") {
    upMsg = "Invalid database file<br><br>" + upload.filename;
    return;
  }
  if (upload.status == UPLOAD_FILE_START) {
    if (LittleFS.exists("/matdb.gz")) {
      LittleFS.remove("/matdb.gz");
    }
    upFile = LittleFS.open("/matdb.gz", "w");
  } else if (upload.status == UPLOAD_FILE_WRITE) {
    if (upFile) {
      upFile.write(upload.buf, upload.currentSize);
    }
  } else if (upload.status == UPLOAD_FILE_END) {
    if (upFile) {
      upFile.close();
      upMsg = "Database update complete, Rebooting";
    }
  }
}

void handleFwUpdate() {
  upMsg = "";
  if (webServer.uri() != "/update.html") {
    upMsg = "Error";
    return;
  }
  HTTPUpload &upload = webServer.upload();
  if (!upload.filename.endsWith(".bin")) {
    upMsg = "Invalid update file<br><br>" + upload.filename;
    return;
  }
  if (upload.status == UPLOAD_FILE_START) {
    if (LittleFS.exists("/update.bin")) {
      LittleFS.remove("/update.bin");
    }
    upFile = LittleFS.open("/update.bin", "w");
  } else if (upload.status == UPLOAD_FILE_WRITE) {
    if (upFile) {
      upFile.write(upload.buf, upload.currentSize);
    }
  } else if (upload.status == UPLOAD_FILE_END) {
    if (upFile) {
      upFile.close();
    }
    updateFw();
  }
}

void updateFw() {
  if (LittleFS.exists("/update.bin")) {
    File updateFile;
    updateFile = LittleFS.open("/update.bin", "r");
    if (updateFile) {
      size_t updateSize = updateFile.size();
      if (updateSize > 0) {
        md5.begin();
        md5.addStream(updateFile, updateSize);
        md5.calculate();
        String md5Hash = md5.toString();
        updateFile.close();
        updateFile = LittleFS.open("/update.bin", "r");
        if (updateFile) {
          uint32_t maxSketchSpace = (ESP.getFreeSketchSpace() - 0x1000) & 0xFFFFF000;
          if (!Update.begin(maxSketchSpace, U_FLASH)) {
            updateFile.close();
            upMsg = "Update failed<br><br>" + errorMsg(Update.getError());
            return;
          }
          int md5BufSize = md5Hash.length() + 1;
          char md5Buf[md5BufSize];
          md5Hash.toCharArray(md5Buf, md5BufSize);
          Update.setMD5(md5Buf);
          long bsent = 0;
          int cprog = 0;
          while (updateFile.available()) {
            uint8_t ibuffer[1];
            updateFile.read((uint8_t *)ibuffer, 1);
            Update.write(ibuffer, sizeof(ibuffer));
            bsent++;
            int progr = ((double)bsent / updateSize) * 100;
            if (progr >= cprog) {
              cprog = progr + 10;
            }
          }
          updateFile.close();
          LittleFS.remove("/update.bin");
          if (Update.end(true)) {
            String uHash = md5Hash.substring(0, 10);
            String iHash = Update.md5String().substring(0, 10);
            iHash.toUpperCase();
            uHash.toUpperCase();
            upMsg = "Uploaded:&nbsp; " + uHash + "<br>Installed: " + iHash + "<br><br>Update complete, Rebooting";
          } else {
            upMsg = "Update failed";
          }
        }
      } else {
        updateFile.close();
        LittleFS.remove("/update.bin");
        upMsg = "Error, file is invalid";
        return;
      }
    }
  } else {
    upMsg = "No update file found";
  }
}

// Build spoolData from a material id (5-digit base.id), a color (hex, with or
// without '#') and a weight label ("1 KG" etc). Shared by the web form and the
// touchscreen UI so both produce byte-identical tags. Persists to LittleFS.
void setSpoolData(String materialType, String materialColor, String materialWeight) {
  materialColor.replace("#", "");
  String filamentId = "1" + materialType;  // material_database.json
  String vendorId = "0276";                // 0276 creality
  String color = "0" + materialColor;
  String filamentLen = GetMaterialLength(materialWeight);
  String serialNum = String(random(100000, 999999));  // 000001
  String reserve = "000000";
  spoolData = "AB124" + vendorId + "A2" + filamentId + color + filamentLen + serialNum + reserve + "00000000";
  File file = LittleFS.open("/spool.ini", "w");
  if (file) {
    file.print(spoolData);
    file.close();
  }
}

void handleSpoolData() {
  if (webServer.hasArg("materialColor") && webServer.hasArg("materialType") && webServer.hasArg("materialWeight")) {
    setSpoolData(webServer.arg("materialType"), webServer.arg("materialColor"), webServer.arg("materialWeight"));
    String htmStr = "OK";
    webServer.setContentLength(htmStr.length());
    webServer.send(200, "text/plain", htmStr);
  } else {
    webServer.send(417, "text/plain", "Expectation Failed");
  }
}

String GetMaterialLength(String materialWeight) {
  if (materialWeight == "1 KG") {
    return "0330";
  } else if (materialWeight == "750 G") {
    return "0247";
  } else if (materialWeight == "600 G") {
    return "0198";
  } else if (materialWeight == "500 G") {
    return "0165";
  } else if (materialWeight == "250 G") {
    return "0082";
  }
  return "0330";
}

String errorMsg(int errnum) {
  if (errnum == UPDATE_ERROR_OK) {
    return "No Error";
  } else if (errnum == UPDATE_ERROR_WRITE) {
    return "Flash Write Failed";
  } else if (errnum == UPDATE_ERROR_ERASE) {
    return "Flash Erase Failed";
  } else if (errnum == UPDATE_ERROR_READ) {
    return "Flash Read Failed";
  } else if (errnum == UPDATE_ERROR_SPACE) {
    return "Not Enough Space";
  } else if (errnum == UPDATE_ERROR_SIZE) {
    return "Bad Size Given";
  } else if (errnum == UPDATE_ERROR_STREAM) {
    return "Stream Read Timeout";
  } else if (errnum == UPDATE_ERROR_MD5) {
    return "MD5 Check Failed";
  } else if (errnum == UPDATE_ERROR_MAGIC_BYTE) {
    return "Magic byte is wrong, not 0xE9";
  } else {
    return "UNKNOWN";
  }
}

void loadConfig() {
  if (LittleFS.exists("/config.ini")) {
    File file = LittleFS.open("/config.ini", "r");
    if (file) {
      String iniData;
      while (file.available()) {
        char chnk = file.read();
        iniData += chnk;
      }
      file.close();
      if (instr(iniData, "AP_SSID=")) {
        AP_SSID = split(iniData, "AP_SSID=", "\r\n");
        AP_SSID.trim();
      }

      if (instr(iniData, "AP_PASS=")) {
        AP_PASS = split(iniData, "AP_PASS=", "\r\n");
        AP_PASS.trim();
      }

      if (instr(iniData, "WIFI_SSID=")) {
        WIFI_SSID = split(iniData, "WIFI_SSID=", "\r\n");
        WIFI_SSID.trim();
      }

      if (instr(iniData, "WIFI_PASS=")) {
        WIFI_PASS = split(iniData, "WIFI_PASS=", "\r\n");
        WIFI_PASS.trim();
      }

      if (instr(iniData, "WIFI_HOST=")) {
        WIFI_HOSTNAME = split(iniData, "WIFI_HOST=", "\r\n");
        WIFI_HOSTNAME.trim();
      }

      if (instr(iniData, "PRINTER_HOST=")) {
        PRINTER_HOSTNAME = split(iniData, "PRINTER_HOST=", "\r\n");
        PRINTER_HOSTNAME.trim();
      }
    }
  } else {
    File file = LittleFS.open("/config.ini", "w");
    if (file) {
      file.print("\r\nAP_SSID=" + AP_SSID + "\r\nAP_PASS=" + AP_PASS + "\r\nWIFI_SSID=" + WIFI_SSID + "\r\nWIFI_PASS=" + WIFI_PASS + "\r\nWIFI_HOST=" + WIFI_HOSTNAME + "\r\nPRINTER_HOST=" + PRINTER_HOSTNAME + "\r\n");
      file.close();
    }
  }

  if (LittleFS.exists("/spool.ini")) {
    File file = LittleFS.open("/spool.ini", "r");
    if (file) {
      String iniData;
      while (file.available()) {
        char chnk = file.read();
        iniData += chnk;
      }
      file.close();
      spoolData = iniData;
    }
  } else {
    File file = LittleFS.open("/spool.ini", "w");
    if (file) {
      file.print(spoolData);
      file.close();
    }
  }
}

String split(String str, String from, String to) {
  String tmpstr = str;
  tmpstr.toLowerCase();
  from.toLowerCase();
  to.toLowerCase();
  int pos1 = tmpstr.indexOf(from);
  int pos2 = tmpstr.indexOf(to, pos1 + from.length());
  String retval = str.substring(pos1 + from.length(), pos2);
  return retval;
}

bool instr(String str, String search) {
  int result = str.indexOf(search);
  if (result == -1) {
    return false;
  }
  return true;
}
