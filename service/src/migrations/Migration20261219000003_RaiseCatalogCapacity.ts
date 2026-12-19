import { Migration } from '@mikro-orm/migrations';

/**
 * Round 3 catalog capacity: 500 newly imported catalog tracks plus existing
 * rows and generation headroom. Raise station defaults to 1000 tracks / 8 GiB
 * and lift existing stations up to at least those floors without lowering
 * operator-configured higher values.
 */
export class Migration20261219000003_RaiseCatalogCapacity extends Migration {
  override name = 'Migration20261219000003_RaiseCatalogCapacity';

  override up(): void | Promise<void> {
    this.addSql(`alter table "stations" alter column "max_tracks" set default 1000;`);
    this.addSql(`alter table "stations" alter column "max_storage_bytes" set default 8589934592;`);
    this.addSql(`update "stations" set "max_tracks" = 1000 where "max_tracks" < 1000;`);
    this.addSql(
      `update "stations" set "max_storage_bytes" = 8589934592 where "max_storage_bytes" < 8589934592;`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql(`update "stations" set "max_storage_bytes" = 1073741824 where "max_storage_bytes" = 8589934592;`);
    this.addSql(`update "stations" set "max_tracks" = 100 where "max_tracks" = 1000;`);
    this.addSql(`alter table "stations" alter column "max_storage_bytes" set default 1073741824;`);
    this.addSql(`alter table "stations" alter column "max_tracks" set default 100;`);
  }
}
