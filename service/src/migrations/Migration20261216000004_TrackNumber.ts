import { Migration } from '@mikro-orm/migrations';

export class Migration20261216000004_TrackNumber extends Migration {
  override name = 'Migration20261216000004_TrackNumber';

  override up(): void | Promise<void> {
    this.addSql(`create sequence "tracks_track_no_seq";`);
    this.addSql(`alter table "tracks" add column "track_no" integer;`);
    this.addSql(`
      with numbered as (
        select "id", row_number() over (order by "created_at" asc, "id" asc) as rn
        from "tracks"
      )
      update "tracks" as t
      set "track_no" = numbered.rn
      from numbered
      where t."id" = numbered."id";
    `);
    this.addSql(`alter table "tracks" alter column "track_no" set not null;`);
    this.addSql(`select setval('tracks_track_no_seq', coalesce((select max("track_no") from "tracks"), 1), exists (select 1 from "tracks"));`);
  }

  override down(): void | Promise<void> {
    this.addSql(`alter table "tracks" drop column "track_no";`);
    this.addSql(`drop sequence "tracks_track_no_seq";`);
  }
}
