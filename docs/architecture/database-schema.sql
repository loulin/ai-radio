-- AI Radio PostgreSQL Schema 蓝图 (v1)
-- 说明：本文件为数据模型的 SQL 参考基线；实际生产与测试环境的数据库迁移
-- 由 service 内的 MikroORM CLI 根据实体定义统一生成与校验。
-- 本文件与 service/src/migrations 中的初始迁移保持一致（约束/索引名称相同），
-- 直接执行后 `mikro-orm schema:update --dump` 应无差异。

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- 1. 电台配置表
CREATE TABLE stations (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    slug                 VARCHAR(64) NOT NULL,
    name                 VARCHAR(120) NOT NULL,
    dj_persona           TEXT NOT NULL,
    dj_voice             VARCHAR(64) NOT NULL,
    music_dna_json       JSONB NOT NULL DEFAULT '{}'::jsonb,
    default_bpm          INTEGER NOT NULL DEFAULT 92,
    default_key          VARCHAR(24) NOT NULL DEFAULT 'C minor',
    default_duration_sec INTEGER NOT NULL DEFAULT 210,
    max_tracks           INTEGER NOT NULL DEFAULT 1000,
    max_storage_bytes    BIGINT NOT NULL DEFAULT 8589934592,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT stations_slug_key UNIQUE (slug),
    CONSTRAINT stations_default_bpm_check CHECK (default_bpm BETWEEN 40 AND 220),
    CONSTRAINT stations_default_duration_sec_check CHECK (default_duration_sec BETWEEN 15 AND 300),
    CONSTRAINT stations_max_tracks_check CHECK (max_tracks > 0),
    CONSTRAINT stations_max_storage_bytes_check CHECK (max_storage_bytes > 0)
);

-- 2. 成曲与缓存资产表（音频可独立淘汰，元数据永久保留）
CREATE TABLE tracks (
    id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    track_no               INTEGER NOT NULL, -- 全局递增曲目编号（按创建时间升序）
    station_id             UUID NOT NULL,
    spec_hash              CHAR(64) NOT NULL,
    title                  VARCHAR(160) NOT NULL,
    caption                TEXT NOT NULL,
    lyrics                 TEXT,
    vocal_style            VARCHAR(120),
    language               VARCHAR(32) NOT NULL DEFAULT 'zh',
    tags                   TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    duration_sec           NUMERIC(8, 2) NOT NULL,
    bpm                    INTEGER,
    musical_key            VARCHAR(24),
    seed                   BIGINT,
    generation_params_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    storage_driver         VARCHAR(24) NOT NULL DEFAULT 'local',
    storage_key            VARCHAR(255),
    audio_codec            VARCHAR(24) NOT NULL DEFAULT 'opus',
    audio_size_bytes       BIGINT NOT NULL DEFAULT 0,
    audio_status           VARCHAR(24) NOT NULL DEFAULT 'pending',
    is_pinned              BOOLEAN NOT NULL DEFAULT FALSE,
    play_count             INTEGER NOT NULL DEFAULT 0,
    last_played_at         TIMESTAMPTZ,
    evicted_at             TIMESTAMPTZ,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT tracks_station_id_fkey FOREIGN KEY (station_id)
        REFERENCES stations (id) ON DELETE RESTRICT,
    CONSTRAINT tracks_duration_sec_check CHECK (duration_sec > 0),
    CONSTRAINT tracks_bpm_check CHECK (bpm BETWEEN 40 AND 220),
    CONSTRAINT tracks_storage_driver_check CHECK (storage_driver IN ('local', 's3')),
    CONSTRAINT tracks_audio_size_bytes_check CHECK (audio_size_bytes >= 0),
    CONSTRAINT tracks_audio_status_check CHECK (audio_status IN ('pending', 'available', 'evicted')),
    CONSTRAINT tracks_play_count_check CHECK (play_count >= 0)
);

CREATE INDEX idx_tracks_station_spec_hash
    ON tracks (station_id, spec_hash)
    WHERE audio_status = 'available';

CREATE INDEX idx_tracks_eviction_order
    ON tracks (station_id, is_pinned, play_count ASC, last_played_at ASC NULLS FIRST)
    WHERE audio_status = 'available';

CREATE INDEX idx_tracks_caption_trgm
    ON tracks USING GIN (caption gin_trgm_ops);

-- 3. 直播房间权威状态表
CREATE TABLE rooms (
    id                         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    station_id                 UUID NOT NULL,
    slug                       VARCHAR(64) NOT NULL,
    name                       VARCHAR(120) NOT NULL,
    mode                       VARCHAR(16) NOT NULL DEFAULT 'public',
    owner_session_id           VARCHAR(64),
    settings_json              JSONB NOT NULL DEFAULT '{}'::jsonb,
    last_active_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    playback_state             VARCHAR(24) NOT NULL DEFAULT 'idle',
    current_track_id           UUID,
    current_play_queue_item_id UUID,
    playback_started_at        TIMESTAMPTZ,
    paused_at                  TIMESTAMPTZ,
    mic_holder_session_id      VARCHAR(64),
    mic_lease_token            VARCHAR(128),
    mic_lease_expires_at       TIMESTAMPTZ,
    version                    INTEGER NOT NULL DEFAULT 1,
    created_at                 TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at                 TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT rooms_slug_key UNIQUE (slug),
    CONSTRAINT rooms_station_id_fkey FOREIGN KEY (station_id)
        REFERENCES stations (id) ON DELETE RESTRICT,
    CONSTRAINT rooms_current_track_id_fkey FOREIGN KEY (current_track_id)
        REFERENCES tracks (id) ON DELETE SET NULL,
    CONSTRAINT rooms_mode_check CHECK (mode IN ('public', 'private')),
    CONSTRAINT rooms_playback_state_check CHECK (playback_state IN ('idle', 'playing', 'dj_holding', 'paused'))
);

-- 4. 点歌单与生成队列表
CREATE TABLE song_requests (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id              UUID NOT NULL,
    station_id           UUID NOT NULL,
    requester_session_id VARCHAR(64) NOT NULL,
    source_type          VARCHAR(24) NOT NULL,
    prompt               TEXT NOT NULL,
    lyrics               TEXT,
    requested_title      VARCHAR(160),
    lyrics_mode          VARCHAR(16) NOT NULL DEFAULT 'default',
    target_bpm           INTEGER,
    target_musical_key   VARCHAR(64),
    vocal_style          VARCHAR(120),
    language             VARCHAR(32) NOT NULL DEFAULT 'zh',
    target_duration_sec  INTEGER NOT NULL DEFAULT 210,
    wait_policy          VARCHAR(16) NOT NULL DEFAULT 'wait',
    status               VARCHAR(24) NOT NULL DEFAULT 'queued',
    priority             INTEGER NOT NULL DEFAULT 100,
    eta_seconds          INTEGER,
    matched_track_id     UUID,
    result_track_id      UUID,
    worker_id            VARCHAR(64),
    lease_expires_at     TIMESTAMPTZ,
    generation_started_at TIMESTAMPTZ,
    attempt_count        INTEGER NOT NULL DEFAULT 0,
    max_attempts         INTEGER NOT NULL DEFAULT 2,
    error_code           VARCHAR(64),
    idempotency_key      VARCHAR(128),
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT song_requests_idempotency_key_key UNIQUE (idempotency_key),
    CONSTRAINT song_requests_room_id_fkey FOREIGN KEY (room_id)
        REFERENCES rooms (id) ON DELETE CASCADE,
    CONSTRAINT song_requests_station_id_fkey FOREIGN KEY (station_id)
        REFERENCES stations (id) ON DELETE RESTRICT,
    CONSTRAINT song_requests_matched_track_id_fkey FOREIGN KEY (matched_track_id)
        REFERENCES tracks (id) ON DELETE SET NULL,
    CONSTRAINT song_requests_result_track_id_fkey FOREIGN KEY (result_track_id)
        REFERENCES tracks (id) ON DELETE SET NULL,
    CONSTRAINT song_requests_source_type_check CHECK (source_type IN ('voice', 'text', 'regenerate', 'autofill')),
    CONSTRAINT song_requests_target_duration_sec_check CHECK (target_duration_sec BETWEEN 15 AND 300),
    CONSTRAINT song_requests_wait_policy_check CHECK (wait_policy IN ('wait', 'old_first')),
    CONSTRAINT song_requests_status_check CHECK (status IN ('queued', 'generating', 'ready', 'playing', 'played', 'cancelled', 'failed')),
    CONSTRAINT song_requests_eta_seconds_check CHECK (eta_seconds >= 0),
    CONSTRAINT song_requests_lyrics_mode_check CHECK (lyrics_mode IN ('default', 'generate', 'none')),
    CONSTRAINT song_requests_target_bpm_check CHECK (target_bpm IS NULL OR (target_bpm BETWEEN 40 AND 220)),
    CONSTRAINT song_requests_attempt_count_check CHECK (attempt_count >= 0),
    CONSTRAINT song_requests_max_attempts_check CHECK (max_attempts > 0)
);

CREATE INDEX idx_song_requests_queue_order
    ON song_requests (status, priority DESC, created_at ASC)
    WHERE status IN ('queued', 'generating');

CREATE UNIQUE INDEX uq_song_requests_one_active_per_session
    ON song_requests (room_id, requester_session_id)
    WHERE status IN ('queued', 'generating') AND source_type IN ('voice', 'text', 'regenerate');

-- 5. 房间播放队列表（与生成队列解耦）
CREATE TABLE play_queue_items (
    id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    room_id                UUID NOT NULL,
    track_id               UUID NOT NULL,
    song_request_id        UUID,
    item_type              VARCHAR(24) NOT NULL,
    status                 VARCHAR(24) NOT NULL DEFAULT 'queued',
    position               BIGINT NOT NULL,
    enqueued_by_session_id VARCHAR(64),
    started_at             TIMESTAMPTZ,
    ended_at               TIMESTAMPTZ,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT play_queue_items_room_id_fkey FOREIGN KEY (room_id)
        REFERENCES rooms (id) ON DELETE CASCADE,
    CONSTRAINT play_queue_items_track_id_fkey FOREIGN KEY (track_id)
        REFERENCES tracks (id) ON DELETE RESTRICT,
    CONSTRAINT play_queue_items_song_request_id_fkey FOREIGN KEY (song_request_id)
        REFERENCES song_requests (id) ON DELETE SET NULL,
    CONSTRAINT play_queue_items_item_type_check CHECK (item_type IN ('requested', 'cached_fallback', 'replay', 'autofill')),
    CONSTRAINT play_queue_items_status_check CHECK (status IN ('queued', 'playing', 'played', 'skipped'))
);

CREATE INDEX idx_play_queue_room_active
    ON play_queue_items (room_id, position ASC)
    WHERE status IN ('queued', 'playing');

-- 6. ACE Music Worker 心跳与吞吐校准表
CREATE TABLE worker_metrics (
    worker_id         VARCHAR(64) PRIMARY KEY,
    model_name        VARCHAR(120) NOT NULL,
    status            VARCHAR(24) NOT NULL DEFAULT 'online',
    throughput_ratio  NUMERIC(6, 3) NOT NULL DEFAULT 2.000,
    active_request_id UUID,
    last_heartbeat_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT worker_metrics_active_request_id_fkey FOREIGN KEY (active_request_id)
        REFERENCES song_requests (id) ON DELETE SET NULL,
    CONSTRAINT worker_metrics_status_check CHECK (status IN ('online', 'busy', 'offline')),
    CONSTRAINT worker_metrics_throughput_ratio_check CHECK (throughput_ratio > 0)
);
