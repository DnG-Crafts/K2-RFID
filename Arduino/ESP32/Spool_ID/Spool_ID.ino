#include <FS.h>
#include <SPI.h>
#include <WiFi.h>
#include <ESPmDNS.h>
#include <WebServer.h>
#include <Update.h>
#include <LittleFS.h>
#include <esp_crt_bundle.h>
#include <esp_http_client.h>
#include "src/includes.h"

#define SS_PIN 5
#define RST_PIN 21
#define SPK_PIN 27

MFRC522 mfrc522(SS_PIN, RST_PIN);
MFRC522::MIFARE_Key key;
MFRC522::MIFARE_Key ekey;
WebServer webServer(80);
AES aes;
File upFile;
String upMsg;
MD5Builder md5;
const char *activeCatalog = "/matdb";
const char *pendingCatalog = "/matdb-github.tmp";
const char *uploadCatalog = "/matdb-upload.tmp";
String catalogTicket;

IPAddress Server_IP(10, 1, 0, 1);
IPAddress Subnet_Mask(255, 255, 255, 0);
String AP_SSID = "K2_RFID";
String AP_PASS = "password";
String WIFI_SSID = "";
String WIFI_PASS = "";
String WIFI_HOSTNAME = "k2.local";
String PRINTER_HOSTNAME = "";


void setup()
{
  LittleFS.begin(true);
  loadConfig();
  SPI.begin();
  mfrc522.PCD_Init();
  key = {255, 255, 255, 255, 255, 255};
  pinMode(SPK_PIN, OUTPUT);
  if (AP_SSID == "" || AP_PASS == "")
  {
    AP_SSID = "K2_RFID";
    AP_PASS = "password";
  }
  WiFi.softAPConfig(Server_IP, Server_IP, Subnet_Mask);
  WiFi.softAP(AP_SSID.c_str(), AP_PASS.c_str());
  WiFi.softAPConfig(Server_IP, Server_IP, Subnet_Mask);

  if (WIFI_SSID != "" && WIFI_PASS != "")
  {
    WiFi.setAutoReconnect(true);
    WiFi.hostname(WIFI_HOSTNAME);
    WiFi.begin(WIFI_SSID.c_str(), WIFI_PASS.c_str());
    if (WiFi.waitForConnectResult() == WL_CONNECTED)
    {
      IPAddress LAN_IP = WiFi.localIP();
    }
  }
  if (WIFI_HOSTNAME != "")
  {
    String mdnsHost = WIFI_HOSTNAME;
    mdnsHost.replace(".local", "");
    MDNS.begin(mdnsHost.c_str());
  }

  webServer.on("/config", HTTP_GET, handleConfig);
  webServer.on("/index.html", HTTP_GET, handleIndex);
  webServer.on("/", HTTP_GET, handleIndex);
  webServer.on("/material_database.json", HTTP_GET, handleDb);
  webServer.on("/github-catalog", HTTP_POST, stageGithubCatalog);
  webServer.on("/github-catalog", HTTP_GET, serveGithubCatalog);
  webServer.on("/github-catalog", HTTP_PUT, installGithubCatalog);
  webServer.on("/config", HTTP_POST, handleConfigP);
  webServer.on("/write-tag", HTTP_POST, handleWriteTag);
  webServer.on("/update.html", HTTP_POST, []() {
    webServer.send(200, "text/plain", upMsg);
    delay(1000);
    ESP.restart();
  }, []() {
    handleFwUpdate();
  });
  webServer.on("/updatedb.html", HTTP_POST, []() {
    webServer.send(200, "text/plain", upMsg);
    delay(1000);
    ESP.restart();
  }, []() {
    handleDbUpdate();
  });
  webServer.onNotFound(handle404);
  webServer.begin();
}


void loop()
{
  webServer.handleClient();
}

bool selectTag()
{
  mfrc522.PCD_StopCrypto1();
  mfrc522.PCD_AntennaOff();
  delay(5);
  mfrc522.PCD_AntennaOn();
  delay(5);
  return mfrc522.PICC_IsNewCardPresent() && mfrc522.PICC_ReadCardSerial();
}

bool selectSameTag(const MFRC522::Uid &expected)
{
  return selectTag() && mfrc522.uid.size == expected.size &&
         memcmp(mfrc522.uid.uidByte, expected.uidByte, expected.size) == 0;
}

const char *writeSpoolTag(const String &data)
{
  if (!selectTag())
    return "Could not read a tag. Place one tag flat on the reader and try again.";

  const MFRC522::PICC_Type type = mfrc522.PICC_GetType(mfrc522.uid.sak);
  if (type != MFRC522::PICC_TYPE_MIFARE_MINI && type != MFRC522::PICC_TYPE_MIFARE_1K &&
      type != MFRC522::PICC_TYPE_MIFARE_4K)
    return "Unsupported tag. Use a MIFARE Classic spool tag.";

  const MFRC522::Uid tag = mfrc522.uid;
  createKey();
  const byte trailer = 7;
  const byte auth = MFRC522::PICC_CMD_MF_AUTH_KEY_A;
  const bool needsKeyUpdate = mfrc522.PCD_Authenticate(auth, trailer, &key, &mfrc522.uid) == MFRC522::STATUS_OK;
  if (!needsKeyUpdate && (!selectSameTag(tag) ||
      mfrc522.PCD_Authenticate(auth, trailer, &ekey, &mfrc522.uid) != MFRC522::STATUS_OK))
    return "Could not authenticate the spool tag. Keep the same tag on the reader and try again.";

  byte encoded[3][16];
  for (byte i = 0; i < 3; i++)
  {
    byte blockData[16];
    memcpy(blockData, data.c_str() + i * 16, sizeof(blockData));
    aes.encrypt(1, blockData, encoded[i]);
    if (mfrc522.MIFARE_Write(4 + i, encoded[i], sizeof(encoded[i])) != MFRC522::STATUS_OK)
      return "Write failed. Keep the same tag on the reader and try again.";
  }

  byte buffer[18];
  byte size = sizeof(buffer);
  if (needsKeyUpdate)
  {
    if (mfrc522.MIFARE_Read(trailer, buffer, &size) != MFRC522::STATUS_OK)
      return "Could not read the tag settings. Keep the same tag on the reader and try again.";

    memcpy(buffer, ekey.keyByte, sizeof(ekey.keyByte));
    memcpy(buffer + 10, ekey.keyByte, sizeof(ekey.keyByte));
    if (mfrc522.MIFARE_Write(trailer, buffer, 16) != MFRC522::STATUS_OK ||
        !selectSameTag(tag) ||
        mfrc522.PCD_Authenticate(auth, trailer, &ekey, &mfrc522.uid) != MFRC522::STATUS_OK)
      return "Could not verify the tag settings. Keep the same tag on the reader and try again.";
  }

  for (byte i = 0; i < 3; i++)
  {
    size = sizeof(buffer);
    if (mfrc522.MIFARE_Read(4 + i, buffer, &size) != MFRC522::STATUS_OK ||
        memcmp(buffer, encoded[i], sizeof(encoded[i])) != 0)
      return "Read-back verification failed. Keep the same tag on the reader and try again.";
  }
  return nullptr;
}

void createKey()
{
  int x = 0;
  byte uid[16];
  byte bufOut[16];
  for (int i = 0; i < 16; i++)
  {
    if (x >= 4)
      x = 0;
    uid[i] = mfrc522.uid.uidByte[x];
    x++;
  }
  aes.encrypt(0, uid, bufOut);
  for (int i = 0; i < 6; i++)
  {
    ekey.keyByte[i] = bufOut[i];
  }
}

void handleIndex()
{
  webServer.send_P(200, "text/html", indexData);
}

void handle404()
{
  webServer.send(404, "text/plain", "Not Found");
}

void handleConfig()
{
  String htmStr = AP_SSID + "|-|" + WIFI_SSID + "|-|" + WIFI_HOSTNAME + "|-|" + PRINTER_HOSTNAME;
  webServer.setContentLength(htmStr.length());
  webServer.send(200, "text/plain", htmStr);
}

void handleConfigP()
{
  if (webServer.hasArg("ap_ssid") && webServer.hasArg("ap_pass") && webServer.hasArg("wifi_ssid") && webServer.hasArg("wifi_pass") && webServer.hasArg("wifi_host") && webServer.hasArg("printer_host"))
  {
    AP_SSID = webServer.arg("ap_ssid");
    if (!webServer.arg("ap_pass").equals("********"))
    {
      AP_PASS = webServer.arg("ap_pass");
    }
    WIFI_SSID = webServer.arg("wifi_ssid");
    if (!webServer.arg("wifi_pass").equals("********"))
    {
      WIFI_PASS = webServer.arg("wifi_pass");
    }
    WIFI_HOSTNAME = webServer.arg("wifi_host");
    PRINTER_HOSTNAME = webServer.arg("printer_host");
    File file = LittleFS.open("/config.ini", "w");
    if (file)
    {
      file.print("\r\nAP_SSID=" + AP_SSID + "\r\nAP_PASS=" + AP_PASS + "\r\nWIFI_SSID=" + WIFI_SSID + "\r\nWIFI_PASS=" + WIFI_PASS + "\r\nWIFI_HOST=" + WIFI_HOSTNAME + "\r\nPRINTER_HOST=" + PRINTER_HOSTNAME + "\r\n");
      file.close();
    }
    String htmStr = "OK";
    webServer.setContentLength(htmStr.length());
    webServer.send(200, "text/plain", htmStr);
    delay(1000);
    ESP.restart();
  }
  else
  {
    webServer.send(417, "text/plain", "Expectation Failed");
  }
}

void streamCatalog(File &file, bool detectEncoding)
{
  if (detectEncoding)
  {
    if (file.read() == 0x1f && file.read() == 0x8b)
      webServer.sendHeader("Content-Encoding", "gzip");
    file.seek(0);
  }
  webServer.sendHeader("Cache-Control", "no-store");
  webServer.streamFile(file, "application/json");
  file.close();
}

void handleDb()
{
  File dataFile = LittleFS.open(activeCatalog, "r");
  const bool active = static_cast<bool>(dataFile);
  if (!dataFile)
    dataFile = LittleFS.open("/matdb.gz", "r");
  if (!dataFile) {
    webServer.sendHeader("Cache-Control", "no-store");
    webServer.sendHeader("Content-Encoding", "gzip");
    webServer.send_P(200, "application/json", material_database, sizeof(material_database));
  }
  else
    streamCatalog(dataFile, active);
}

void stageGithubCatalog()
{
  const String url = webServer.arg("url");
  const String prefix = "https://raw.githubusercontent.com/";
  if (!url.startsWith(prefix) || !url.endsWith(".json") || url.length() > 512 ||
      strspn(url.c_str() + prefix.length(), "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._/") != url.length() - prefix.length())
  {
    webServer.send(400, "text/plain", "Enter a raw.githubusercontent.com JSON URL.");
    return;
  }
  if (WiFi.status() != WL_CONNECTED)
  {
    webServer.send(503, "text/plain", "The ESP32 needs internet access through Wi-Fi.");
    return;
  }
  if (time(nullptr) < 1700000000)
  {
    configTime(0, 0, "pool.ntp.org", "time.cloudflare.com");
    struct tm now;
    if (!getLocalTime(&now, 6000))
    {
      webServer.send(503, "text/plain", "Could not synchronize the ESP32 clock for HTTPS.");
      return;
    }
  }

  catalogTicket = "";
  LittleFS.remove(pendingCatalog);
  esp_http_client_config_t options = {};
  options.url = url.c_str();
  options.crt_bundle_attach = esp_crt_bundle_attach;
  options.disable_auto_redirect = true;
  options.timeout_ms = 7000;
  esp_http_client_handle_t request = esp_http_client_init(&options);
  if (!request)
  {
    webServer.send(502, "text/plain", "Could not start the GitHub download.");
    return;
  }

  // Keep space available for staging the next firmware update.
  const size_t maxBytes = 128 * 1024;
  esp_http_client_set_header(request, "Accept-Encoding", "gzip");
  size_t total = 0;
  bool complete = false;
  if (esp_http_client_open(request, 0) == ESP_OK)
  {
    const int64_t length = esp_http_client_fetch_headers(request);
    if (esp_http_client_get_status_code(request) == 200 && length >= 0 &&
        static_cast<uint64_t>(length) <= maxBytes)
    {
      File file = LittleFS.open(pendingCatalog, "w");
      if (file)
      {
        char buffer[1024];
        const unsigned long started = millis();
        while (millis() - started < 25000)
        {
          const int count = esp_http_client_read(request, buffer, sizeof(buffer));
          if (count <= 0)
          {
            complete = count == 0 && total > 0 && esp_http_client_is_complete_data_received(request);
            break;
          }
          if (total + count > maxBytes || file.write(reinterpret_cast<uint8_t *>(buffer), count) != static_cast<size_t>(count))
            break;
          total += count;
          delay(1);
        }
        file.close();
      }
    }
  }
  esp_http_client_cleanup(request);
  if (!complete)
  {
    LittleFS.remove(pendingCatalog);
    webServer.send(502, "text/plain", "GitHub download failed, was incomplete, or exceeded 128 KB in storage.");
    return;
  }
  catalogTicket = String(esp_random(), HEX);
  webServer.send(200, "text/plain", catalogTicket);
}

void serveGithubCatalog()
{
  if (!catalogTicket.isEmpty() && webServer.arg("ticket") == catalogTicket)
  {
    File file = LittleFS.open(pendingCatalog, "r");
    if (file)
    {
      streamCatalog(file, true);
      return;
    }
  }
  webServer.send(409, "text/plain", "The staged download is no longer available.");
}

void installGithubCatalog()
{
  if (catalogTicket.isEmpty() || webServer.arg("ticket") != catalogTicket)
  {
    webServer.send(409, "text/plain", "The staged download is no longer available.");
    return;
  }
  catalogTicket = "";
  if (!LittleFS.rename(pendingCatalog, activeCatalog))
  {
    webServer.send(500, "text/plain", "Could not install the downloaded catalog.");
    return;
  }
  webServer.send(200, "text/plain", "Catalog updated from GitHub.");
}

void handleDbUpdate()
{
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
    catalogTicket = "";
    LittleFS.remove(pendingCatalog);
    upMsg = "Database upload failed.";
    upFile = LittleFS.open(uploadCatalog, "w");
  } else if (upload.status == UPLOAD_FILE_WRITE) {
    if (upFile && upFile.write(upload.buf, upload.currentSize) != upload.currentSize)
      upFile.close();
  } else if (upload.status == UPLOAD_FILE_END) {
    if (upFile) {
      upFile.close();
      if (upload.totalSize > 0 && LittleFS.rename(uploadCatalog, activeCatalog))
        upMsg = "Database update complete, Rebooting";
    }
    LittleFS.remove(uploadCatalog);
  } else if (upload.status == UPLOAD_FILE_ABORTED) {
    if (upFile) upFile.close();
    LittleFS.remove(uploadCatalog);
  }
}

void handleFwUpdate()
{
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

void updateFw()
{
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
          md5Hash.toCharArray(md5Buf, md5BufSize) ;
          Update.setMD5(md5Buf);
          long bsent = 0;
          int cprog = 0;
          while (updateFile.available()) {
            uint8_t ibuffer[1];
            updateFile.read((uint8_t *)ibuffer, 1);
            Update.write(ibuffer, sizeof(ibuffer));
            bsent++;
            int progr = ((double)bsent /  updateSize) * 100;
            if (progr >= cprog) {
              cprog = progr + 10;
            }
          }
          updateFile.close();
          LittleFS.remove("/update.bin");
          if (Update.end(true))
          {
            String uHash = md5Hash.substring(0, 10);
            String iHash = Update.md5String().substring(0, 10);
            iHash.toUpperCase();
            uHash.toUpperCase();
            upMsg = "Uploaded:&nbsp; " + uHash + "<br>Installed: " + iHash + "<br><br>Update complete, Rebooting";
          }
          else
          {
            upMsg = "Update failed";
          }
        }
      }
      else {
        updateFile.close();
        LittleFS.remove("/update.bin");
        upMsg = "Error, file is invalid";
        return;
      }
    }
  }
  else
  {
    upMsg = "No update file found";
  }
}

void handleWriteTag()
{
  String color = webServer.arg("materialColor");
  if (color.startsWith("#"))
    color.remove(0, 1);
  const String material = webServer.arg("materialType");
  const String length = GetMaterialLength(webServer.arg("materialWeight"));
  const char *hex = "0123456789abcdefABCDEF";
  const char *materialIdCharacters = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
  if (color.length() != 6 || strspn(color.c_str(), hex) != 6 ||
      material.length() != 5 || strspn(material.c_str(), materialIdCharacters) != 5 || length.isEmpty())
  {
    webServer.send(400, "text/plain", "Select a valid filament, weight and color before writing.");
    return;
  }

  const String serial = String(random(100000, 999999));
  const String data = "AB1240276A21" + material + "0" + color + length + serial + "00000000000000";
  const char *error = writeSpoolTag(data);
  mfrc522.PICC_HaltA();
  mfrc522.PCD_StopCrypto1();
  tone(SPK_PIN, error ? 400 : 1000, 200);

  if (error)
    webServer.send(409, "text/plain", error);
  else
  {
    color.toUpperCase();
    webServer.send(200, "text/plain", "Tag written and verified: #" + color);
  }
}

String GetMaterialLength(String materialWeight)
{
  if (materialWeight == "1 KG")
  {
    return "0330";
  }
  else if (materialWeight == "750 G")
  {
    return "0247";
  }
  else if (materialWeight == "600 G")
  {
    return "0198";
  }
  else if (materialWeight == "500 G")
  {
    return "0165";
  }
  else if (materialWeight == "250 G")
  {
    return "0082";
  }
  return "";
}

String errorMsg(int errnum)
{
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

void loadConfig()
{
  if (LittleFS.exists("/config.ini"))
  {
    File file = LittleFS.open("/config.ini", "r");
    if (file)
    {
      String iniData;
      while (file.available())
      {
        char chnk = file.read();
        iniData += chnk;
      }
      file.close();
      if (instr(iniData, "AP_SSID="))
      {
        AP_SSID = split(iniData, "AP_SSID=", "\r\n");
        AP_SSID.trim();
      }

      if (instr(iniData, "AP_PASS="))
      {
        AP_PASS = split(iniData, "AP_PASS=", "\r\n");
        AP_PASS.trim();
      }

      if (instr(iniData, "WIFI_SSID="))
      {
        WIFI_SSID = split(iniData, "WIFI_SSID=", "\r\n");
        WIFI_SSID.trim();
      }

      if (instr(iniData, "WIFI_PASS="))
      {
        WIFI_PASS = split(iniData, "WIFI_PASS=", "\r\n");
        WIFI_PASS.trim();
      }

      if (instr(iniData, "WIFI_HOST="))
      {
        WIFI_HOSTNAME = split(iniData, "WIFI_HOST=", "\r\n");
        WIFI_HOSTNAME.trim();
      }

      if (instr(iniData, "PRINTER_HOST="))
      {
        PRINTER_HOSTNAME = split(iniData, "PRINTER_HOST=", "\r\n");
        PRINTER_HOSTNAME.trim();
      }
      
    }
  }
  else
  {
    File file = LittleFS.open("/config.ini", "w");
    if (file)
    {
      file.print("\r\nAP_SSID=" + AP_SSID + "\r\nAP_PASS=" + AP_PASS + "\r\nWIFI_SSID=" + WIFI_SSID + "\r\nWIFI_PASS=" + WIFI_PASS + "\r\nWIFI_HOST=" + WIFI_HOSTNAME + "\r\nPRINTER_HOST=" + PRINTER_HOSTNAME + "\r\n");
      file.close();
    }
  }

}

String split(String str, String from, String to)
{
  String tmpstr = str;
  tmpstr.toLowerCase();
  from.toLowerCase();
  to.toLowerCase();
  int pos1 = tmpstr.indexOf(from);
  int pos2 = tmpstr.indexOf(to, pos1 + from.length());
  String retval = str.substring(pos1 + from.length(), pos2);
  return retval;
}

bool instr(String str, String search)
{
  int result = str.indexOf(search);
  if (result == -1)
  {
    return false;
  }
  return true;
}
