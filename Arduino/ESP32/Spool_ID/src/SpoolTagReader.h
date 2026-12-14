#pragma once

#include <Arduino.h>
#include <SPI.h>

struct SpoolTag
{
  byte uid[10];
  byte uidSize;
  bool classic;
};

#ifdef SPOOL_RFID_PN532
#include <PN532.h>
#include <PN532_SPI.h>

class SpoolTagReader
{
public:
  explicit SpoolTagReader(byte ss) : transport(SPI, ss) {}

  bool begin()
  {
    transport.begin();
    SPI.setFrequency(1000000);
    transport.wakeup();

    const byte version[] = {PN532_COMMAND_GETFIRMWAREVERSION};
    byte response[4];
    if (exchange(version, sizeof(version), response, sizeof(response)) != sizeof(response) ||
        response[0] != 0x32)
      return false;

    const byte configureSam[] = {PN532_COMMAND_SAMCONFIGURATION, 0x01, 0x14, 0x00};
    const byte configureRetries[] = {PN532_COMMAND_RFCONFIGURATION, 0x05, 0xFF, 0x01, 0x02};
    return exchange(configureSam, sizeof(configureSam), response, sizeof(response)) == 0 &&
           exchange(configureRetries, sizeof(configureRetries), response, sizeof(response)) == 0;
  }

  bool select(SpoolTag &tag)
  {
    finish();
    if (!setField(false)) return false;
    delay(5);
    if (!setField(true)) return false;
    delay(5);

    const byte command[] = {PN532_COMMAND_INLISTPASSIVETARGET, 1, PN532_MIFARE_ISO14443A};
    byte response[64];
    const int size = exchange(command, sizeof(command), response, sizeof(response));
    if (size < 6 || response[0] != 1 || !response[1])
      return false;

    target = response[1];
    const byte uidSize = response[5];
    if (uidSize < 4 || uidSize > sizeof(tag.uid) || size < 6 + uidSize)
      return false;

    const byte sak = response[4] & 0x7F;
    tag.classic = sak == 0x08 || sak == 0x09 || sak == 0x18;
    tag.uidSize = uidSize;
    memcpy(tag.uid, response + 6, uidSize);
    return true;
  }

  bool authenticate(byte block, const SpoolTag &tag, const byte key[6])
  {
    byte command[14] = {PN532_COMMAND_INDATAEXCHANGE, target, MIFARE_CMD_AUTH_A, block};
    memcpy(command + 4, key, 6);
    memcpy(command + 10, tag.uid + tag.uidSize - 4, 4);
    byte status;
    return exchange(command, sizeof(command), &status, sizeof(status)) == 1 && status == 0;
  }

  bool readBlock(byte block, byte data[16])
  {
    const byte command[] = {PN532_COMMAND_INDATAEXCHANGE, target, MIFARE_CMD_READ, block};
    byte response[17];
    if (exchange(command, sizeof(command), response, sizeof(response)) != sizeof(response) ||
        response[0] != 0)
      return false;
    memcpy(data, response + 1, 16);
    return true;
  }

  bool writeBlock(byte block, byte data[16])
  {
    byte command[20] = {PN532_COMMAND_INDATAEXCHANGE, target, MIFARE_CMD_WRITE, block};
    memcpy(command + 4, data, 16);
    byte status;
    return exchange(command, sizeof(command), &status, sizeof(status)) == 1 && status == 0;
  }

  void finish()
  {
    if (target)
    {
      const byte command[] = {PN532_COMMAND_INRELEASE, target};
      byte status;
      exchange(command, sizeof(command), &status, sizeof(status));
      target = 0;
    }
  }

private:
  PN532_SPI transport;
  byte target = 0;

  int exchange(const byte *command, byte size, byte *response, byte capacity)
  {
    if (transport.writeCommand(command, size) != 0)
      return -1;
    return transport.readResponse(response, capacity, 1000);
  }

  bool setField(bool enabled)
  {
    const byte command[] = {PN532_COMMAND_RFCONFIGURATION, 0x01, static_cast<byte>(enabled)};
    byte response;
    return exchange(command, sizeof(command), &response, sizeof(response)) == 0;
  }
};

#else
#include "MFRC522/MFRC522.h"

class SpoolTagReader
{
public:
  SpoolTagReader(byte ss, byte reset) : reader(ss, reset) {}

  bool begin()
  {
    SPI.begin();
    reader.PCD_Init();
    const byte version = reader.PCD_ReadRegister(MFRC522::VersionReg);
    return version != 0 && version != 0xFF;
  }

  bool select(SpoolTag &tag)
  {
    reader.PCD_StopCrypto1();
    reader.PCD_AntennaOff();
    delay(5);
    reader.PCD_AntennaOn();
    delay(5);
    if (!reader.PICC_IsNewCardPresent() || !reader.PICC_ReadCardSerial())
      return false;

    const MFRC522::PICC_Type type = reader.PICC_GetType(reader.uid.sak);
    tag.classic = type == MFRC522::PICC_TYPE_MIFARE_MINI ||
                  type == MFRC522::PICC_TYPE_MIFARE_1K || type == MFRC522::PICC_TYPE_MIFARE_4K;
    tag.uidSize = reader.uid.size;
    memcpy(tag.uid, reader.uid.uidByte, tag.uidSize);
    return true;
  }

  bool authenticate(byte block, const SpoolTag &, const byte key[6])
  {
    MFRC522::MIFARE_Key authKey;
    memcpy(authKey.keyByte, key, sizeof(authKey.keyByte));
    return reader.PCD_Authenticate(MFRC522::PICC_CMD_MF_AUTH_KEY_A, block, &authKey, &reader.uid) ==
           MFRC522::STATUS_OK;
  }

  bool readBlock(byte block, byte data[16])
  {
    byte buffer[18];
    byte size = sizeof(buffer);
    if (reader.MIFARE_Read(block, buffer, &size) != MFRC522::STATUS_OK || size < 16)
      return false;
    memcpy(data, buffer, 16);
    return true;
  }

  bool writeBlock(byte block, byte data[16])
  {
    return reader.MIFARE_Write(block, data, 16) == MFRC522::STATUS_OK;
  }

  void finish()
  {
    reader.PICC_HaltA();
    reader.PCD_StopCrypto1();
  }

private:
  MFRC522 reader;
};
#endif
