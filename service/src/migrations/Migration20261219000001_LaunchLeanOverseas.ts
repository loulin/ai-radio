import { Migration } from '@mikro-orm/migrations';

export class Migration20261219000001_LaunchLeanOverseas extends Migration {
  override name = 'Migration20261219000001_LaunchLeanOverseas';

  override up(): void | Promise<void> {
    this.addSql(`
      create table if not exists "launch_runtime_config" (
        "id" smallint primary key check ("id" = 1),
        "config_json" jsonb not null default '{}'::jsonb,
        "flags_version" integer not null default 1 check ("flags_version" >= 1),
        "updated_at" timestamptz not null default now()
      );
    `);
    this.addSql(
      `insert into "launch_runtime_config" ("id", "config_json", "flags_version") values (1, '{}'::jsonb, 1) on conflict ("id") do nothing;`,
    );

    this.addSql(`
      create table if not exists "launch_usage_counters" (
        "day" date not null,
        "scope" text not null,
        "subject" text not null,
        "count" integer not null default 0 check ("count" >= 0),
        "updated_at" timestamptz not null default now(),
        primary key ("day", "scope", "subject")
      );
    `);

    this.addSql(`
      create table if not exists "launch_schedule_state" (
        "id" smallint primary key check ("id" = 1),
        "schedule_version" integer not null default 1 check ("schedule_version" >= 1),
        "updated_at" timestamptz not null default now()
      );
    `);
    this.addSql(
      `insert into "launch_schedule_state" ("id", "schedule_version") values (1, 1) on conflict ("id") do nothing;`,
    );

    this.addSql(`
      create table if not exists "launch_requests" (
        "id" uuid primary key default gen_random_uuid(),
        "guest_token_id" uuid not null,
        "idempotency_key" text null,
        "prompt" text not null,
        "outcome" text not null check ("outcome" in ('library_match', 'queued', 'no_match')),
        "status" text not null,
        "degraded" boolean not null default false,
        "disabled_reason" text null,
        "track_id" uuid null references "tracks" ("id") on delete set null,
        "song_request_id" uuid null references "song_requests" ("id") on delete set null,
        "result_json" jsonb not null,
        "created_at" timestamptz not null default now(),
        "updated_at" timestamptz not null default now()
      );
    `);
    this.addSql(
      `create unique index if not exists "uq_launch_requests_token_idempotency" on "launch_requests" ("guest_token_id", "idempotency_key") where "idempotency_key" is not null;`,
    );
    this.addSql(
      `create index if not exists "idx_launch_requests_song_request" on "launch_requests" ("song_request_id");`,
    );
    this.addSql(
      `create index if not exists "idx_launch_requests_token_created" on "launch_requests" ("guest_token_id", "created_at" desc);`,
    );

    this.addSql(`
      create table if not exists "launch_upcoming" (
        "id" uuid primary key default gen_random_uuid(),
        "track_id" uuid not null references "tracks" ("id") on delete cascade,
        "request_id" uuid null references "launch_requests" ("id") on delete set null,
        "song_request_id" uuid null references "song_requests" ("id") on delete set null,
        "source" text not null check ("source" in ('library_match', 'generated')),
        "created_at" timestamptz not null default now()
      );
    `);
    this.addSql(
      `create index if not exists "idx_launch_upcoming_fifo" on "launch_upcoming" ("created_at" asc, "id" asc);`,
    );
    this.addSql(
      `create index if not exists "idx_launch_upcoming_track" on "launch_upcoming" ("track_id");`,
    );

    this.addSql(`
      create table if not exists "launch_schedule_segments" (
        "id" uuid primary key default gen_random_uuid(),
        "track_id" uuid not null references "tracks" ("id") on delete cascade,
        "launch_upcoming_id" uuid null references "launch_upcoming" ("id") on delete set null,
        "started_at_ms" bigint not null,
        "ends_at_ms" bigint not null,
        "duration_ms" integer not null check ("duration_ms" > 0),
        "schedule_version" integer not null,
        "created_at" timestamptz not null default now(),
        constraint "launch_schedule_segments_window_check" check ("ends_at_ms" = "started_at_ms" + "duration_ms")
      );
    `);
    this.addSql(
      `create index if not exists "idx_launch_schedule_segments_window" on "launch_schedule_segments" ("started_at_ms", "ends_at_ms");`,
    );
    this.addSql(
      `create index if not exists "idx_launch_schedule_segments_upcoming" on "launch_schedule_segments" ("launch_upcoming_id");`,
    );

    this.addSql(`
      create table if not exists "launch_track_takedowns" (
        "track_id" uuid primary key references "tracks" ("id") on delete cascade,
        "reason" text null,
        "taken_down_at" timestamptz not null default now()
      );
    `);

    this.addSql(`
      create table if not exists "launch_reports" (
        "id" uuid primary key default gen_random_uuid(),
        "track_id" uuid null,
        "request_id" uuid null,
        "reason" text not null check ("reason" in ('copyright', 'sexual_content', 'hate_harassment', 'violence', 'misinformation', 'other')),
        "details" text null check ("details" is null or char_length("details") <= 1000),
        "guest_token_id" uuid null,
        "status" text not null default 'received' check ("status" in ('received', 'reviewed', 'actioned', 'dismissed')),
        "created_at" timestamptz not null default now()
      );
    `);
    this.addSql(
      `create index if not exists "idx_launch_reports_track" on "launch_reports" ("track_id");`,
    );
    this.addSql(
      `create index if not exists "idx_launch_reports_created" on "launch_reports" ("created_at" desc);`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql('drop table if exists "launch_reports" cascade;');
    this.addSql('drop table if exists "launch_track_takedowns" cascade;');
    this.addSql('drop table if exists "launch_schedule_segments" cascade;');
    this.addSql('drop table if exists "launch_upcoming" cascade;');
    this.addSql('drop table if exists "launch_requests" cascade;');
    this.addSql('drop table if exists "launch_schedule_state" cascade;');
    this.addSql('drop table if exists "launch_usage_counters" cascade;');
    this.addSql('drop table if exists "launch_runtime_config" cascade;');
  }
}
