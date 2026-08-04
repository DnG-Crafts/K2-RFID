// ===========================================================================
//  audio.ino  -  Beep feedback via the onboard ES8311 codec + speaker port
//  Board: Freenove ESP32-S3 2.8" Display (FNK0104A).
//
//  The speaker is NOT a simple buzzer - it runs through an ES8311 codec
//  (I2C control, same bus as the touch panel) into an amplifier. So a "beep"
//  means: init the codec, then stream a short generated sine tone over I2S.
//
//  Everything here is BEST-EFFORT: if the codec/I2S fails to start, gAudioReady
//  stays false and the beep calls become no-ops. The device keeps working with
//  on-screen + RGB-LED feedback. (The vendored es8311.cpp was patched to return
//  errors instead of ESP_ERROR_CHECK aborting, so a bad codec can't bootloop.)
// ===========================================================================
#include <Wire.h>
#include <ESP_I2S.h>
#include "src/Audio/es8311.h"

// -- audio pins for FNK0104AB (from Freenove's music example) ----------------
#define I2S_MCK   4    // master clock
#define I2S_BCK   5    // bit clock
#define I2S_WS    7    // word select / LRCLK
#define I2S_DOUT  8    // data to codec (playback)
#define I2S_DIN   6    // data from codec (mic, unused here)
#define AMP_EN    1    // speaker amplifier enable
#define AUDIO_SDA 16   // shared I2C bus (also the touch panel)
#define AUDIO_SCL 15

#define AUDIO_RATE 16000   // must match es8311 EXAMPLE_SAMPLE_RATE

static I2SClass audioI2S;
static bool     gAudioReady = false;

void audioInit() {
  pinMode(AMP_EN, OUTPUT);
  digitalWrite(AMP_EN, LOW);                  // LOW enables the speaker amp on
                                              // this board (per Freenove's example)

  // Codec control is on the shared I2C bus; make sure it's up at 400 kHz.
  Wire.begin(AUDIO_SDA, AUDIO_SCL, 400000);

  audioI2S.setPins(I2S_BCK, I2S_WS, I2S_DOUT, I2S_DIN, I2S_MCK);
  if (!audioI2S.begin(I2S_MODE_STD, AUDIO_RATE, I2S_DATA_BIT_WIDTH_16BIT,
                      I2S_SLOT_MODE_STEREO, I2S_STD_SLOT_LEFT)) {
    return;                                   // I2S failed -> stay silent
  }
  if (es8311_codec_init() != ESP_OK) {
    return;                                   // codec failed -> stay silent
  }
  gAudioReady = true;

  beepStart();                                // confirm the speaker works at boot
}

// Play a sine tone. Blocks for ~ms milliseconds (only ever called on the
// result screen, so a short block is fine). A tiny attack/decay envelope
// avoids click/pop at the edges.
static void playTone(float freq, uint16_t ms, int16_t amp) {
  if (!gAudioReady) return;
  const int total = (int)((long)AUDIO_RATE * ms / 1000);
  const int CHUNK = 128;                       // frames per write
  int16_t buf[CHUNK * 2];                       // stereo interleaved
  const double step = 2.0 * PI * freq / AUDIO_RATE;
  const int ramp = 96;                          // samples of fade in/out
  double ph = 0;
  int done = 0;
  while (done < total) {
    int n = (total - done < CHUNK) ? (total - done) : CHUNK;
    for (int i = 0; i < n; i++) {
      int idx = done + i;
      double env = 1.0;
      if (idx < ramp)             env = (double)idx / ramp;
      else if (total - idx < ramp) env = (double)(total - idx) / ramp;
      int16_t s = (int16_t)(sin(ph) * amp * env);
      buf[i * 2]     = s;
      buf[i * 2 + 1] = s;
      ph += step;
      if (ph > 2 * PI) ph -= 2 * PI;
    }
    audioI2S.write((uint8_t*)buf, n * 4);       // 4 bytes/frame (stereo 16-bit)
    done += n;
  }
}

void beepOk() {
  // two quick rising beeps
  playTone(1568, 90, 7000);
  delay(30);
  playTone(2093, 130, 7000);
}

void beepFail() {
  // two low buzzes
  playTone(400, 160, 8000);
  delay(70);
  playTone(400, 160, 8000);
}

// Short rising two-tone chime at boot so you can confirm the speaker works.
void beepStart() {
  playTone(1047, 120, 6000);   // C6
  delay(40);
  playTone(1568, 140, 6000);   // G6
}

// Single short blip when any tag is presented (proximity feedback, any screen).
void beepDetect() {
  playTone(2093, 70, 6000);    // C7
}
