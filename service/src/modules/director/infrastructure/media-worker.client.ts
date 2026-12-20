import { Injectable, Logger } from '@nestjs/common';
import type { RoomSettingsDto } from '../../../common/domain.types';
import { resolveInternalToken } from '../../../common/runtime-secrets';

export type MediaCommand =
  | {
      type: 'play_track';
      storage_key: string;
      track_id: string;
      title: string;
      crossfade_ms: number;
      restart?: boolean;
    }
  | { type: 'preload_track'; storage_key: string; track_id: string }
  | { type: 'pause' }
  | { type: 'resume' }
  | { type: 'force_dj_announce'; kind: string; instructions: string }
  | { type: 'update_audio_settings'; settings: RoomSettingsDto }
  | { type: 'close_room' };

export interface MediaCommandResult {
  ok: boolean;
  status: number | null;
}

@Injectable()
export class MediaWorkerClient {
  private readonly logger = new Logger(MediaWorkerClient.name);

  private getBaseUrl(): string {
    const host = process.env.MEDIA_WORKER_HOST ?? '127.0.0.1';
    const port = process.env.MEDIA_WORKER_PORT ?? '3310';
    return `http://${host}:${port}`;
  }

  private getInternalToken(): string {
    return resolveInternalToken();
  }

  async sendRoomCommandWithStatus(
    roomSlug: string,
    command: MediaCommand,
  ): Promise<MediaCommandResult> {
    const endpoint = `${this.getBaseUrl()}/media/v1/rooms/${encodeURIComponent(roomSlug)}/commands`;
    try {
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Internal-Token': this.getInternalToken(),
        },
        body: JSON.stringify(command),
        signal: AbortSignal.timeout(3000),
      });
      if (!res.ok) {
        this.logger.warn(`Media worker command ${command.type} returned ${res.status}`);
        return { ok: false, status: res.status };
      }
      return { ok: true, status: res.status };
    } catch (err) {
      this.logger.warn(`Media worker unreachable for ${command.type}: ${String(err)}`);
      return { ok: false, status: null };
    }
  }

  async sendRoomCommand(roomSlug: string, command: MediaCommand): Promise<boolean> {
    return (await this.sendRoomCommandWithStatus(roomSlug, command)).ok;
  }

  async deleteAudioAsset(storageKey: string): Promise<boolean> {
    const endpoint = `${this.getBaseUrl()}/media/v1/storage/delete`;
    try {
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Internal-Token': this.getInternalToken(),
        },
        body: JSON.stringify({ storage_key: storageKey }),
        signal: AbortSignal.timeout(3000),
      });
      return res.ok;
    } catch (err) {
      this.logger.warn(`Failed to delete audio asset ${storageKey}: ${String(err)}`);
      return false;
    }
  }

  async fetchAudioAsset(storageKey: string): Promise<Buffer | null> {
    const endpoint = `${this.getBaseUrl()}/media/v1/storage/audio?storage_key=${encodeURIComponent(storageKey)}`;
    try {
      const res = await fetch(endpoint, {
        headers: { 'X-Internal-Token': this.getInternalToken() },
        signal: AbortSignal.timeout(30_000),
      });
      if (!res.ok) {
        this.logger.warn(`Media worker audio download for ${storageKey} returned ${res.status}`);
        return null;
      }
      return Buffer.from(await res.arrayBuffer());
    } catch (err) {
      this.logger.warn(`Failed to fetch audio asset ${storageKey}: ${String(err)}`);
      return null;
    }
  }
}
