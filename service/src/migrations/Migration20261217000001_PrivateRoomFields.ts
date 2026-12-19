import { Migration } from '@mikro-orm/migrations';

export class Migration20261217000001_PrivateRoomFields extends Migration {
  override name = 'Migration20261217000001_PrivateRoomFields';

  override up(): void | Promise<void> {
    this.addSql(`alter table "rooms" add column if not exists "owner_session_id" varchar(64) null;`);
    this.addSql(
      `alter table "rooms" add column if not exists "settings_json" jsonb not null default '{}'::jsonb;`,
    );
    this.addSql(
      `alter table "rooms" add column if not exists "last_active_at" timestamptz not null default now();`,
    );
    this.addSql(
      `create index if not exists "idx_rooms_owner_private" on "rooms" ("owner_session_id") where "mode" = 'private';`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql(`drop index if exists "idx_rooms_owner_private";`);
    this.addSql(`alter table "rooms" drop column if exists "last_active_at";`);
    this.addSql(`alter table "rooms" drop column if exists "settings_json";`);
    this.addSql(`alter table "rooms" drop column if exists "owner_session_id";`);
  }
}
