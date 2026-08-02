// AUTO-GENERATED from material_database.json (K2-RFID). 40 materials.
// Each material: 5-digit base.id -> tag filamentId = "1" + id
#pragma once

struct Material { const char* id; const char* name; };

static const Material MATERIALS[] = {
  { "00001", "Generic PLA" },
  { "00002", "Generic PLA-Silk" },
  { "00003", "Generic PETG" },
  { "00004", "Generic ABS" },
  { "00005", "Generic TPU" },
  { "00006", "Generic PLA-CF" },
  { "00007", "Generic ASA" },
  { "00008", "Generic PA" },
  { "00009", "Generic PA-CF" },
  { "00010", "Generic BVOH" },
  { "00011", "Generic PVA" },
  { "00012", "Generic HIPS" },
  { "00013", "Generic PET-CF" },
  { "00014", "Generic PETG-CF" },
  { "00015", "Generic PA6-CF" },
  { "00016", "Generic PAHT-CF" },
  { "00017", "Generic PPS" },
  { "00018", "Generic PPS-CF" },
  { "00019", "Generic PP" },
  { "00020", "Generic PET" },
  { "00021", "Generic PC" },
  { "01001", "Hyper PLA" },
  { "02001", "Hyper PLA-CF" },
  { "06002", "Hyper PETG" },
  { "03001", "Hyper ABS" },
  { "04001", "CR-PLA" },
  { "05001", "CR-Silk" },
  { "06001", "CR-PETG" },
  { "07001", "CR-ABS" },
  { "08001", "Ender-PLA" },
  { "09001", "EN-PLA+" },
  { "10001", "HP-TPU" },
  { "11001", "CR-Nylon" },
  { "13001", "CR-PLA Carbon" },
  { "14001", "CR-PLA Matte" },
  { "15001", "CR-PLA Fluo" },
  { "16001", "CR-TPU" },
  { "17001", "CR-Wood" },
  { "18001", "HP Ultra PLA" },
  { "19001", "HP-ASA" },
};
static const int MATERIAL_COUNT = 40;

// Indices into MATERIALS[] shown as the quick-pick grid on the Material screen
static const int PRESET_MATERIALS[] = { 0, 1, 2, 3, 4, 6, 5, 20 };
static const int PRESET_MATERIAL_COUNT = 8;

struct Swatch { const char* name; uint32_t rgb; };
static const Swatch COLORS[] = {
  { "White", 0xFFFFFF },
  { "Black", 0x000000 },
  { "Gray", 0x808080 },
  { "Silver", 0xD8D8D8 },
  { "Red", 0xFF0000 },
  { "Orange", 0xF38E24 },
  { "Yellow", 0xFEFF01 },
  { "Gold", 0xF8D531 },
  { "Green", 0x52D048 },
  { "Teal", 0x00FEBE },
  { "Cyan", 0x3498DB },
  { "Blue", 0x0000FF },
  { "Navy", 0x154C79 },
  { "Purple", 0xB700F3 },
  { "Magenta", 0xEE301A },
  { "Pink", 0xFA5959 },
};
static const int COLOR_COUNT = 16;

struct Weight { const char* label; const char* len; };
static const Weight WEIGHTS[] = {
  { "1 KG", "0330" },
  { "750 G", "0247" },
  { "600 G", "0198" },
  { "500 G", "0165" },
  { "250 G", "0082" },
};
static const int WEIGHT_COUNT = 5;

