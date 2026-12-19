package dngsoftware.spoolid;

import androidx.room.Database;
import androidx.room.RoomDatabase;

/** Must stay a top level class: Room finds its generated implementation by name. */
@Database(entities = {Filament.class}, version = 1, exportSchema = false)
public abstract class FilamentDatabase extends RoomDatabase {
    public abstract MatDB matDB();
}
