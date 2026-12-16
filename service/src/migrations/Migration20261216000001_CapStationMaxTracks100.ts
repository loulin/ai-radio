import { Migration } from '@mikro-orm/migrations';

export class Migration20261216000001_CapStationMaxTracks100 extends Migration {
  override name = 'Migration20261216000001_CapStationMaxTracks100';

  override up(): void | Promise<void> {
    this.addSql(`alter table "stations" alter column "max_tracks" set default 100;`);
    this.addSql(`update "stations" set "max_tracks" = 100 where "max_tracks" > 100;`);
  }

  override down(): void | Promise<void> {
    this.addSql(`alter table "stations" alter column "max_tracks" set default 200;`);
  }
}
