import { Migration } from '@mikro-orm/migrations';

export class Migration20261217114400 extends Migration {
  override name = 'Migration20261217114400';

  override up(): void {
    this.addSql(
      `alter table "song_requests" add column if not exists "requested_title" varchar(160) null;`,
    );
    this.addSql(
      `alter table "song_requests" add column if not exists "lyrics_mode" varchar(16) not null default 'default';`,
    );
    this.addSql(`alter table "song_requests" add column if not exists "target_bpm" integer null;`);
    this.addSql(
      `alter table "song_requests" add column if not exists "target_musical_key" varchar(64) null;`,
    );
    this.addSql(
      `alter table "song_requests" add constraint "song_requests_lyrics_mode_check" check (lyrics_mode in ('default', 'generate', 'none'));`,
    );
    this.addSql(
      `alter table "song_requests" add constraint "song_requests_target_bpm_check" check (target_bpm is null or (target_bpm between 40 and 220));`,
    );
  }

  override down(): void {
    this.addSql(
      `alter table "song_requests" drop constraint if exists "song_requests_target_bpm_check";`,
    );
    this.addSql(
      `alter table "song_requests" drop constraint if exists "song_requests_lyrics_mode_check";`,
    );
    this.addSql(`alter table "song_requests" drop column if exists "target_musical_key";`);
    this.addSql(`alter table "song_requests" drop column if exists "target_bpm";`);
    this.addSql(`alter table "song_requests" drop column if exists "lyrics_mode";`);
    this.addSql(`alter table "song_requests" drop column if exists "requested_title";`);
  }
}
