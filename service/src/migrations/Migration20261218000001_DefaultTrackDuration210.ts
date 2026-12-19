import { Migration } from '@mikro-orm/migrations';

export class Migration20261218000001_DefaultTrackDuration210 extends Migration {
  override name = 'Migration20261218000001_DefaultTrackDuration210';

  override up(): void | Promise<void> {
    // Typical songs run about 3:30; keep explicitly customised values intact.
    this.addSql(
      `update "stations" set "default_duration_sec" = 210 where "default_duration_sec" = 60;`,
    );
    this.addSql(`alter table "stations" alter column "default_duration_sec" set default 210;`);
    this.addSql(
      `alter table "song_requests" alter column "target_duration_sec" set default 210;`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql(
      `update "stations" set "default_duration_sec" = 60 where "default_duration_sec" = 210;`,
    );
    this.addSql(`alter table "stations" alter column "default_duration_sec" set default 60;`);
    this.addSql(
      `alter table "song_requests" alter column "target_duration_sec" set default 60;`,
    );
  }
}
