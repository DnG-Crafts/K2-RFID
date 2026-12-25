package dngsoftware.spoolid;

public final class Constants {

    private Constants() {
    }

    public static final String[] MATERIAL_WEIGHTS = {"1 KG", "750 G", "600 G", "500 G", "250 G"};
    private static final String[] MATERIAL_LENGTHS = {"0330", "0247", "0198", "0165", "0082"};
    private static final int[] MATERIAL_GRAMS = {1000, 750, 600, 500, 250};

    private static int indexOf(String[] values, String value) {
        for (int i = 0; i < values.length; i++) {
            if (values[i].equals(value)) return i;
        }
        return 0;
    }

    public static String lengthForWeight(String weight) {
        return MATERIAL_LENGTHS[indexOf(MATERIAL_WEIGHTS, weight)];
    }

    public static int weightIndexForLength(String length) {
        return indexOf(MATERIAL_LENGTHS, length);
    }

    public static int gramsForWeight(String weight) {
        return MATERIAL_GRAMS[indexOf(MATERIAL_WEIGHTS, weight)];
    }

    public static final String[] PRINTER_TYPES = {"K2", "K1", "HI", "i7", "K3"};

    public static final String NOZZLE = "0.4";

    public static final int[] PRESET_COLORS = {
            0xFF25C4DA, 0xFF0099A7, 0xFF0B359A, 0xFF0A4AB6, 0xFF11B6EE, 0xFF90C6F5, 0xFFFA7C0C,
            0xFFF7B30F, 0xFFE5C20F, 0xFFB18F2E, 0xFF8D766D, 0xFF6C4E43, 0xFFE62E2E, 0xFFEE2862,
            0xFFEA2A2B, 0xFFE83D89, 0xFFAE2E65, 0xFF611C8B, 0xFF8D60C7, 0xFFB287C9, 0xFF006764,
            0xFF018D80, 0xFF42B5AE, 0xFF1D822D, 0xFF54B351, 0xFF72E115, 0xFF474747, 0xFF668798,
            0xFFB1BEC6, 0xFF58636E, 0xFFF8E911, 0xFFF6D311, 0xFFF2EFCE, 0xFFFFFFFF, 0xFF000000
    };

    public static final String[] FILAMENT_VENDORS = {
            "3Dgenius", "3DJake", "3DXTECH", "3D BEST-Q", "3D Hero", "3D-Fuel", "Aceaddity",
            "AddNorth", "Amazon Basics", "AMOLEN", "Ankermake", "Anycubic", "Atomic", "AzureFilm",
            "BASF", "Bblife", "BCN3D", "Beyond Plastic", "California Filament", "Capricorn", "CC3D",
            "Colour Dream", "colorFabb", "Comgrow", "Cookiecad", "Creality", "CERPRiSE",
            "Das Filament", "DO3D", "DOW", "DSM", "Duramic", "ELEGOO", "Eryone", "Essentium",
            "eSUN", "Extrudr", "Fiberforce", "Fiberlogy", "FilaCube", "Filamentive", "Fillamentum",
            "FLASHFORGE", "Formfutura", "Francofil", "FilamentOne", "Fil X", "GEEETECH", "Generic",
            "Giantarm", "Gizmo Dorks", "GreenGate3D", "HATCHBOX", "Hello3D", "IC3D", "IEMAI",
            "IIID Max", "INLAND", "iProspect", "iSANMATE", "Justmaker", "Keene Village Plastics",
            "Kexcelled", "LDO", "MakerBot", "MatterHackers", "MIKA3D", "NinjaTek", "Nobufil",
            "Novamaker", "OVERTURE", "OVVNYXE", "Polymaker", "Priline", "Printed Solid",
            "Protopasta", "Prusament", "Push Plastic", "R3D", "Re-pet3D", "Recreus", "Regen",
            "Sain SMART", "SliceWorx", "Snapmaker", "SnoLabs", "Spectrum", "SUNLU", "TTYT3D",
            "Tianse", "UltiMaker", "Valment", "Verbatim", "VO3D", "Voxelab", "VOXELPLA", "YOOPAI",
            "Yousu", "Ziro", "Zyltech"};

    public static final String[] FILAMENT_TYPES = {
            "ABS", "ASA", "HIPS", "PA", "PA-CF", "PC", "PLA", "PLA-CF", "PVA", "PP", "TPU", "PETG",
            "BVOH", "PET-CF", "PETG-CF", "PA6-CF", "PAHT-CF", "PPS", "PPS-CF", "PET", "ASA-CF",
            "PA-GF", "PETG-GF", "PP-CF", "PCTG"};

    /** Factory root password of each printer family. */
    public static String defaultSshPassword(String printerType) {
        String type = printerType.toLowerCase(java.util.Locale.ROOT);
        if (type.contains("hi")) return "Creality2024";
        if (type.contains("k1")) return "creality_2023";
        if (type.contains("i7")) return "creality_2025";
        return "creality_2024";
    }
}
