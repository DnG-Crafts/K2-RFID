# ESP32 material catalog and color presets

Download a catalog for your printer, such as [the K2 catalog](../../db/k2.json), save it as `material_database.json` and use **Update Database** on the ESP32.

For a direct update, open **Database Updater**, enter the public raw GitHub URL for the catalog, and click **Update From GitHub**. The ESP32 downloads the file over HTTPS. The page checks the downloaded catalog before installing it. The ESP32 needs internet access on its Wi-Fi network and reserves up to 128 KB of flash for the downloaded file. GitHub can send a larger JSON catalog within this limit using gzip.

The ESP32 groups catalog profiles by brand. The chosen entry's material ID must also resolve on the printer. Install the matching profile on the printer if its catalog lacks the ID.

To add named colors, add them to the optional `result.colorPresets` object. Use the exact catalog brand name and six-digit hex colors. For example, an entry for a brand named `Example Filaments` looks like this:

```json
{
  "Example Filaments": {
    "Deep Blue": "#034E89",
    "Warm White": "#F5F5F4"
  }
}
```

Upload the full edited catalog with **Update Database**. **Update From Printer** carries the writer's palettes forward if the printer supplies a catalog without a `colorPresets` object.

Place a single tag on the reader and click **Write Tag**. The writer reads back the payload and displays the RGB it verified.
