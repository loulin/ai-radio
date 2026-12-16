import { Migration } from '@mikro-orm/migrations';

export class Migration20261215000001_InitialSchema extends Migration {

  override name = 'Migration20261215000001_InitialSchema';

  override up(): void | Promise<void> {
    this.addSql(`create extension if not exists pgcrypto;`);
    this.addSql(`create extension if not exists pg_trgm;`);

    this.addSql(`create table "stations" ("id" uuid not null default gen_random_uuid(), "slug" varchar(64) not null, "name" varchar(120) not null, "dj_persona" text not null, "dj_voice" varchar(64) not null, "music_dna_json" jsonb not null default '{}', "default_bpm" int not null default 92, "default_key" varchar(24) not null default 'C minor', "default_duration_sec" int not null default 60, "max_tracks" int not null default 200, "max_storage_bytes" bigint not null default '1073741824', "created_at" timestamptz not null default now(), "updated_at" timestamptz not null default now(), primary key ("id"));`);
    this.addSql(`alter table "stations" add constraint "stations_slug_key" unique ("slug");`);
    this.addSql(`alter table "stations" add constraint "stations_default_bpm_check" check (default_bpm between 40 and 220);`);
    this.addSql(`alter table "stations" add constraint "stations_default_duration_sec_check" check (default_duration_sec between 15 and 300);`);
    this.addSql(`alter table "stations" add constraint "stations_max_tracks_check" check (max_tracks > 0);`);
    this.addSql(`alter table "stations" add constraint "stations_max_storage_bytes_check" check (max_storage_bytes > 0);`);

    this.addSql(`create table "tracks" ("id" uuid not null default gen_random_uuid(), "station_id" uuid not null, "spec_hash" char(64) not null, "title" varchar(160) not null, "caption" text not null, "lyrics" text null, "vocal_style" varchar(120) null, "language" varchar(32) not null default 'zh', "tags" text[] not null default ARRAY[]::text[], "duration_sec" numeric(8,2) not null, "bpm" int null, "musical_key" varchar(24) null, "seed" bigint null, "generation_params_json" jsonb not null default '{}', "storage_driver" varchar(24) not null default 'local', "storage_key" varchar(255) null, "audio_codec" varchar(24) not null default 'opus', "audio_size_bytes" bigint not null default '0', "audio_status" varchar(24) not null default 'pending', "is_pinned" boolean not null default false, "play_count" int not null default 0, "last_played_at" timestamptz null, "evicted_at" timestamptz null, "created_at" timestamptz not null default now(), "updated_at" timestamptz not null default now(), primary key ("id"));`);
    this.addSql(`create index "idx_tracks_caption_trgm" on "tracks" using gin ("caption" gin_trgm_ops);`);
    this.addSql(`create index "idx_tracks_eviction_order" on "tracks" ("station_id", "is_pinned", "play_count" ASC, "last_played_at" ASC nulls FIRST) where audio_status = 'available';`);
    this.addSql(`create index "idx_tracks_station_spec_hash" on "tracks" ("station_id", "spec_hash") where audio_status = 'available';`);
    this.addSql(`alter table "tracks" add constraint "tracks_duration_sec_check" check (duration_sec > 0);`);
    this.addSql(`alter table "tracks" add constraint "tracks_bpm_check" check (bpm between 40 and 220);`);
    this.addSql(`alter table "tracks" add constraint "tracks_storage_driver_check" check (storage_driver in ('local', 's3'));`);
    this.addSql(`alter table "tracks" add constraint "tracks_audio_size_bytes_check" check (audio_size_bytes >= 0);`);
    this.addSql(`alter table "tracks" add constraint "tracks_audio_status_check" check (audio_status in ('pending', 'available', 'evicted'));`);
    this.addSql(`alter table "tracks" add constraint "tracks_play_count_check" check (play_count >= 0);`);

    this.addSql(`create table "rooms" ("id" uuid not null default gen_random_uuid(), "station_id" uuid not null, "slug" varchar(64) not null, "name" varchar(120) not null, "mode" varchar(16) not null default 'public', "playback_state" varchar(24) not null default 'idle', "current_track_id" uuid null, "current_play_queue_item_id" uuid null, "playback_started_at" timestamptz null, "paused_at" timestamptz null, "mic_holder_session_id" varchar(64) null, "mic_lease_token" varchar(128) null, "mic_lease_expires_at" timestamptz null, "version" int not null default 1, "created_at" timestamptz not null default now(), "updated_at" timestamptz not null default now(), primary key ("id"));`);
    this.addSql(`alter table "rooms" add constraint "rooms_slug_key" unique ("slug");`);
    this.addSql(`alter table "rooms" add constraint "rooms_mode_check" check (mode in ('public', 'private'));`);
    this.addSql(`alter table "rooms" add constraint "rooms_playback_state_check" check (playback_state in ('idle', 'playing', 'dj_holding', 'paused'));`);

    this.addSql(`create table "song_requests" ("id" uuid not null default gen_random_uuid(), "room_id" uuid not null, "station_id" uuid not null, "requester_session_id" varchar(64) not null, "source_type" varchar(24) not null, "prompt" text not null, "lyrics" text null, "vocal_style" varchar(120) null, "language" varchar(32) not null default 'zh', "target_duration_sec" int not null default 60, "wait_policy" varchar(16) not null default 'wait', "status" varchar(24) not null default 'queued', "priority" int not null default 100, "eta_seconds" int null, "matched_track_id" uuid null, "result_track_id" uuid null, "worker_id" varchar(64) null, "lease_expires_at" timestamptz null, "generation_started_at" timestamptz null, "attempt_count" int not null default 0, "max_attempts" int not null default 2, "error_code" varchar(64) null, "idempotency_key" varchar(128) null, "created_at" timestamptz not null default now(), "updated_at" timestamptz not null default now(), primary key ("id"));`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_idempotency_key_key" unique ("idempotency_key");`);
    this.addSql(`create index "idx_song_requests_queue_order" on "song_requests" ("status", "priority" DESC, "created_at" ASC) where status in ('queued', 'generating');`);
    this.addSql(`create unique index "uq_song_requests_one_active_per_session" on "song_requests" ("room_id", "requester_session_id") where status in ('queued', 'generating') and source_type in ('voice', 'text', 'regenerate');`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_source_type_check" check (source_type in ('voice', 'text', 'regenerate', 'autofill'));`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_target_duration_sec_check" check (target_duration_sec between 15 and 300);`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_wait_policy_check" check (wait_policy in ('wait', 'old_first'));`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_status_check" check (status in ('queued', 'generating', 'ready', 'playing', 'played', 'cancelled', 'failed'));`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_eta_seconds_check" check (eta_seconds >= 0);`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_attempt_count_check" check (attempt_count >= 0);`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_max_attempts_check" check (max_attempts > 0);`);

    this.addSql(`create table "play_queue_items" ("id" uuid not null default gen_random_uuid(), "room_id" uuid not null, "track_id" uuid not null, "song_request_id" uuid null, "item_type" varchar(24) not null, "status" varchar(24) not null default 'queued', "position" bigint not null, "enqueued_by_session_id" varchar(64) null, "started_at" timestamptz null, "ended_at" timestamptz null, "created_at" timestamptz not null default now(), primary key ("id"));`);
    this.addSql(`create index "idx_play_queue_room_active" on "play_queue_items" ("room_id", "position" ASC) where status in ('queued', 'playing');`);
    this.addSql(`alter table "play_queue_items" add constraint "play_queue_items_item_type_check" check (item_type in ('requested', 'cached_fallback', 'replay', 'autofill'));`);
    this.addSql(`alter table "play_queue_items" add constraint "play_queue_items_status_check" check (status in ('queued', 'playing', 'played', 'skipped'));`);

    this.addSql(`create table "worker_metrics" ("worker_id" varchar(64) not null, "model_name" varchar(120) not null, "status" varchar(24) not null default 'online', "throughput_ratio" numeric(6,3) not null default '2.000', "active_request_id" uuid null, "last_heartbeat_at" timestamptz not null default now(), "updated_at" timestamptz not null default now(), primary key ("worker_id"));`);
    this.addSql(`alter table "worker_metrics" add constraint "worker_metrics_status_check" check (status in ('online', 'busy', 'offline'));`);
    this.addSql(`alter table "worker_metrics" add constraint "worker_metrics_throughput_ratio_check" check (throughput_ratio > 0);`);

    this.addSql(`alter table "tracks" add constraint "tracks_station_id_fkey" foreign key ("station_id") references "stations" ("id") on delete restrict;`);

    this.addSql(`alter table "rooms" add constraint "rooms_station_id_fkey" foreign key ("station_id") references "stations" ("id") on delete restrict;`);
    this.addSql(`alter table "rooms" add constraint "rooms_current_track_id_fkey" foreign key ("current_track_id") references "tracks" ("id") on delete set null;`);

    this.addSql(`alter table "song_requests" add constraint "song_requests_room_id_fkey" foreign key ("room_id") references "rooms" ("id") on delete cascade;`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_station_id_fkey" foreign key ("station_id") references "stations" ("id") on delete restrict;`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_matched_track_id_fkey" foreign key ("matched_track_id") references "tracks" ("id") on delete set null;`);
    this.addSql(`alter table "song_requests" add constraint "song_requests_result_track_id_fkey" foreign key ("result_track_id") references "tracks" ("id") on delete set null;`);

    this.addSql(`alter table "play_queue_items" add constraint "play_queue_items_room_id_fkey" foreign key ("room_id") references "rooms" ("id") on delete cascade;`);
    this.addSql(`alter table "play_queue_items" add constraint "play_queue_items_track_id_fkey" foreign key ("track_id") references "tracks" ("id") on delete restrict;`);
    this.addSql(`alter table "play_queue_items" add constraint "play_queue_items_song_request_id_fkey" foreign key ("song_request_id") references "song_requests" ("id") on delete set null;`);

    this.addSql(`alter table "worker_metrics" add constraint "worker_metrics_active_request_id_fkey" foreign key ("active_request_id") references "song_requests" ("id") on delete set null;`);
  }

  override async down(): Promise<void> {
    this.addSql(`drop table if exists "worker_metrics" cascade;`);
    this.addSql(`drop table if exists "play_queue_items" cascade;`);
    this.addSql(`drop table if exists "song_requests" cascade;`);
    this.addSql(`drop table if exists "rooms" cascade;`);
    this.addSql(`drop table if exists "tracks" cascade;`);
    this.addSql(`drop table if exists "stations" cascade;`);
  }

}
