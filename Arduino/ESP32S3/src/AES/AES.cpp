#include "AES.h"

static byte s_fwd [256] PROGMEM =
{
99, 124, 119, 123, 242, 107, 111, 197, 48, 1, 103, 43, 254, 215, 171, 118, 
202, 130, 201, 125, 250, 89, 71, 240, 173, 212, 162, 175, 156, 164, 114, 192, 
183, 253, 147, 38, 54, 63, 247, 204, 52, 165, 229, 241, 113, 216, 49, 21, 
4, 199, 35, 195, 24, 150, 5, 154, 7, 18, 128, 226, 235, 39, 178, 117, 
9, 131, 44, 26, 27, 110, 90, 160, 82, 59, 214, 179, 41, 227, 47, 132, 
83, 209, 0, 237, 32, 252, 177, 91, 106, 203, 190, 57, 74, 76, 88, 207, 
208, 239, 170, 251, 67, 77, 51, 133, 69, 249, 2, 127, 80, 60, 159, 168, 
81, 163, 64, 143, 146, 157, 56, 245, 188, 182, 218, 33, 16, 255, 243, 210, 
205, 12, 19, 236, 95, 151, 68, 23, 196, 167, 126, 61, 100, 93, 25, 115, 
96, 129, 79, 220, 34, 42, 144, 136, 70, 238, 184, 20, 222, 94, 11, 219, 
224, 50, 58, 10, 73, 6, 36, 92, 194, 211, 172, 98, 145, 149, 228, 121, 
231, 200, 55, 109, 141, 213, 78, 169, 108, 86, 244, 234, 101, 122, 174, 8, 
186, 120, 37, 46, 28, 166, 180, 198, 232, 221, 116, 31, 75, 189, 139, 138, 
112, 62, 181, 102, 72, 3, 246, 14, 97, 53, 87, 185, 134, 193, 29, 158, 
225, 248, 152, 17, 105, 217, 142, 148, 155, 30, 135, 233, 206, 85, 40, 223, 
140, 161, 137, 13, 191, 230, 66, 104, 65, 153, 45, 15, 176, 84, 187, 22
};

static byte u_key [16] =
{
  113, 51, 98, 117, 94, 116, 49, 110, 113, 102, 90, 40, 112, 102, 36, 49
};

static byte d_key [16] =
{
  72, 64, 67, 70, 107, 82, 110, 122, 64, 75, 65, 116, 66, 74, 112, 50
};

#define f2(x) ((x) & 0x80 ? (x << 1) ^ 0x011B : x << 1)
#define d2(x) (((x) >> 1) ^ ((x) & 1 ? 0x008D : 0))

static byte s_box(byte x)
{
  return pgm_read_byte(&s_fwd[x]);
}

void copy_n_bytes(byte *d, byte *s, byte nn)
{
  while (nn >= 4)
  {
    *d++ = *s++;
    *d++ = *s++;
    *d++ = *s++;
    *d++ = *s++;
    nn -= 4;
  }
  while (nn--)
    *d++ = *s++;
}

static void copy_and_key(byte *d, byte *s, byte *k)
{
  for (byte i = 0; i < 16; i += 4)
  {
    *d++ = *s++ ^ *k++;
    *d++ = *s++ ^ *k++;
    *d++ = *s++ ^ *k++;
    *d++ = *s++ ^ *k++;
  }
}

static void shift_sub_rows(byte st[16])
{
  st[0] = s_box(st[0]);
  st[4] = s_box(st[4]);
  st[8] = s_box(st[8]);
  st[12] = s_box(st[12]);

  byte tt = st[1];
  st[1] = s_box(st[5]);
  st[5] = s_box(st[9]);
  st[9] = s_box(st[13]);
  st[13] = s_box(tt);

  tt = st[2];
  st[2] = s_box(st[10]);
  st[10] = s_box(tt);
  tt = st[6];
  st[6] = s_box(st[14]);
  st[14] = s_box(tt);

  tt = st[15];
  st[15] = s_box(st[11]);
  st[11] = s_box(st[7]);
  st[7] = s_box(st[3]);
  st[3] = s_box(tt);
}

static void mix_sub_columns(byte dt[16], byte st[16])
{
  byte j = 5;
  byte k = 10;
  byte l = 15;
  for (byte i = 0; i < 16; i += 4)
  {
    byte a = st[i];
    byte b = st[j];
    j = (j + 4) & 15;
    byte c = st[k];
    k = (k + 4) & 15;
    byte d = st[l];
    l = (l + 4) & 15;
    byte a1 = s_box(a), b1 = s_box(b), c1 = s_box(c), d1 = s_box(d);
    byte a2 = f2(a1), b2 = f2(b1), c2 = f2(c1), d2 = f2(d1);
    dt[i] = a2 ^ b2 ^ b1 ^ c1 ^ d1;
    dt[i + 1] = a1 ^ b2 ^ c2 ^ c1 ^ d1;
    dt[i + 2] = a1 ^ b1 ^ c2 ^ d2 ^ d1;
    dt[i + 3] = a2 ^ a1 ^ b1 ^ c1 ^ d2;
  }
}

byte AES::set_key(int keytype)
{
  byte hi;
  hi = 11 << 4;
  if (keytype == 1){
    copy_n_bytes(key_sched, d_key, 16);
  }else{
    copy_n_bytes(key_sched, u_key, 16);
  }
  byte t[4];
  byte next = 16;
  for (byte cc = 16, rc = 1; cc < hi; cc += 4)
  {
    for (byte i = 0; i < 4; i++)
      t[i] = key_sched[cc - 4 + i];
    if (cc == next)
    {
      next += 16;
      byte ttt = t[0];
      t[0] = s_box(t[1]) ^ rc;
      t[1] = s_box(t[2]);
      t[2] = s_box(t[3]);
      t[3] = s_box(ttt);
      rc = f2(rc);
    }
    byte tt = cc - 16;
    for (byte i = 0; i < 4; i++)
      key_sched[cc + i] = key_sched[tt + i] ^ t[i];
  }
  return 0;
}

int AES::encrypt(int keytype, byte plain[16], byte cipher[16])
{
	set_key(keytype);
    byte s1[16], r;
    copy_and_key(s1, plain, (byte *)(key_sched));

    for (r = 1; r < 10; r++)
    {
      byte s2[16];
      mix_sub_columns(s2, s1);
      copy_and_key(s1, s2, (byte *)(key_sched + r * 16));
    }
    shift_sub_rows(s1);
    copy_and_key(cipher, s1, (byte *)(key_sched + r * 16));
  return 0;
}

// ---------------------------------------------------------------------------
//  Decryption (inverse cipher). The forward encrypt() above is standard
//  AES-128; this is the textbook equivalent inverse cipher, reusing the same
//  key schedule (set_key). Used to read spool data back off a written tag.
//  State layout matches the forward path: column-major, index = col*4 + row.
// ---------------------------------------------------------------------------
static const byte s_inv[256] PROGMEM =
{
  0x52,0x09,0x6a,0xd5,0x30,0x36,0xa5,0x38,0xbf,0x40,0xa3,0x9e,0x81,0xf3,0xd7,0xfb,
  0x7c,0xe3,0x39,0x82,0x9b,0x2f,0xff,0x87,0x34,0x8e,0x43,0x44,0xc4,0xde,0xe9,0xcb,
  0x54,0x7b,0x94,0x32,0xa6,0xc2,0x23,0x3d,0xee,0x4c,0x95,0x0b,0x42,0xfa,0xc3,0x4e,
  0x08,0x2e,0xa1,0x66,0x28,0xd9,0x24,0xb2,0x76,0x5b,0xa2,0x49,0x6d,0x8b,0xd1,0x25,
  0x72,0xf8,0xf6,0x64,0x86,0x68,0x98,0x16,0xd4,0xa4,0x5c,0xcc,0x5d,0x65,0xb6,0x92,
  0x6c,0x70,0x48,0x50,0xfd,0xed,0xb9,0xda,0x5e,0x15,0x46,0x57,0xa7,0x8d,0x9d,0x84,
  0x90,0xd8,0xab,0x00,0x8c,0xbc,0xd3,0x0a,0xf7,0xe4,0x58,0x05,0xb8,0xb3,0x45,0x06,
  0xd0,0x2c,0x1e,0x8f,0xca,0x3f,0x0f,0x02,0xc1,0xaf,0xbd,0x03,0x01,0x13,0x8a,0x6b,
  0x3a,0x91,0x11,0x41,0x4f,0x67,0xdc,0xea,0x97,0xf2,0xcf,0xce,0xf0,0xb4,0xe6,0x73,
  0x96,0xac,0x74,0x22,0xe7,0xad,0x35,0x85,0xe2,0xf9,0x37,0xe8,0x1c,0x75,0xdf,0x6e,
  0x47,0xf1,0x1a,0x71,0x1d,0x29,0xc5,0x89,0x6f,0xb7,0x62,0x0e,0xaa,0x18,0xbe,0x1b,
  0xfc,0x56,0x3e,0x4b,0xc6,0xd2,0x79,0x20,0x9a,0xdb,0xc0,0xfe,0x78,0xcd,0x5a,0xf4,
  0x1f,0xdd,0xa8,0x33,0x88,0x07,0xc7,0x31,0xb1,0x12,0x10,0x59,0x27,0x80,0xec,0x5f,
  0x60,0x51,0x7f,0xa9,0x19,0xb5,0x4a,0x0d,0x2d,0xe5,0x7a,0x9f,0x93,0xc9,0x9c,0xef,
  0xa0,0xe0,0x3b,0x4d,0xae,0x2a,0xf5,0xb0,0xc8,0xeb,0xbb,0x3c,0x83,0x53,0x99,0x61,
  0x17,0x2b,0x04,0x7e,0xba,0x77,0xd6,0x26,0xe1,0x69,0x14,0x63,0x55,0x21,0x0c,0x7d
};

static byte i_box(byte x)
{
  return pgm_read_byte(&s_inv[x]);
}

// Multiply in GF(2^8) with the AES reduction polynomial 0x11B.
static byte gmul(byte a, byte b)
{
  byte p = 0;
  for (byte i = 0; i < 8; i++)
  {
    if (b & 1) p ^= a;
    byte hi = a & 0x80;
    a <<= 1;
    if (hi) a ^= 0x1B;
    b >>= 1;
  }
  return p;
}

static void inv_sub_bytes(byte st[16])
{
  for (byte i = 0; i < 16; i++)
    st[i] = i_box(st[i]);
}

static void inv_shift_rows(byte st[16])
{
  byte t;
  // row 1: rotate right by 1  (indices 1,5,9,13)
  t = st[13]; st[13] = st[9]; st[9] = st[5]; st[5] = st[1]; st[1] = t;
  // row 2: rotate by 2        (indices 2,6,10,14)
  t = st[2];  st[2] = st[10]; st[10] = t;
  t = st[6];  st[6] = st[14]; st[14] = t;
  // row 3: rotate right by 3  (indices 3,7,11,15)
  t = st[3];  st[3] = st[7];  st[7] = st[11]; st[11] = st[15]; st[15] = t;
}

static void inv_mix_columns(byte st[16])
{
  for (byte c = 0; c < 16; c += 4)
  {
    byte a0 = st[c], a1 = st[c + 1], a2 = st[c + 2], a3 = st[c + 3];
    st[c]     = gmul(a0, 14) ^ gmul(a1, 11) ^ gmul(a2, 13) ^ gmul(a3, 9);
    st[c + 1] = gmul(a0, 9)  ^ gmul(a1, 14) ^ gmul(a2, 11) ^ gmul(a3, 13);
    st[c + 2] = gmul(a0, 13) ^ gmul(a1, 9)  ^ gmul(a2, 14) ^ gmul(a3, 11);
    st[c + 3] = gmul(a0, 11) ^ gmul(a1, 13) ^ gmul(a2, 9)  ^ gmul(a3, 14);
  }
}

int AES::decrypt(int keytype, byte cipher[16], byte plain[16])
{
  set_key(keytype);
  byte s[16];
  copy_and_key(s, cipher, (byte *)(key_sched + 10 * 16));   // AddRoundKey(10)
  inv_shift_rows(s);
  inv_sub_bytes(s);
  for (byte r = 9; r >= 1; r--)
  {
    copy_and_key(s, s, (byte *)(key_sched + r * 16));        // AddRoundKey(r)
    inv_mix_columns(s);
    inv_shift_rows(s);
    inv_sub_bytes(s);
  }
  copy_and_key(plain, s, (byte *)(key_sched));               // AddRoundKey(0)
  return 0;
}
