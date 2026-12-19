import { Injectable, Logger } from '@nestjs/common';
import type { IncomingMessage } from 'node:http';
import type { Server as HttpServer } from 'node:http';
import { WebSocket, WebSocketServer } from 'ws';

export type RoomEventName =
  | 'room.snapshot'
  | 'room.state'
  | 'playback.changed'
  | 'queue.updated'
  | 'request.status_changed'
  | 'room.mic_changed'
  | 'dj.status_changed';

export interface RoomEventEnvelope<T = unknown> {
  event: RoomEventName;
  room_id: string;
  version: number;
  timestamp: string;
  payload: T;
}

@Injectable()
export class RoomRealtimeGateway {
  private readonly logger = new Logger(RoomRealtimeGateway.name);
  private wss: WebSocketServer | null = null;
  private readonly rooms = new Map<string, Set<WebSocket>>();
  private snapshotProvider: ((roomSlug: string) => Promise<{ roomId: string; version: number; payload: unknown } | null>) | null =
    null;

  setSnapshotProvider(
    provider: (roomSlug: string) => Promise<{ roomId: string; version: number; payload: unknown } | null>,
  ): void {
    this.snapshotProvider = provider;
  }

  attach(server: HttpServer): void {
    if (this.wss) return;
    this.wss = new WebSocketServer({ noServer: true });

    server.on('upgrade', (request: IncomingMessage, socket, head) => {
      const urlPath = (request.url ?? '').split('?')[0];
      const match = /^\/ws\/rooms\/([a-zA-Z0-9_-]+)$/.exec(urlPath);
      if (!match) {
        return;
      }
      const roomSlug = match[1];
      this.wss?.handleUpgrade(request, socket, head, (ws) => {
        void this.handleConnection(roomSlug, ws);
      });
    });
  }

  private async handleConnection(roomSlug: string, ws: WebSocket): Promise<void> {
    let clients = this.rooms.get(roomSlug);
    if (!clients) {
      clients = new Set<WebSocket>();
      this.rooms.set(roomSlug, clients);
    }
    clients.add(ws);

    ws.on('close', () => {
      clients?.delete(ws);
      if (clients && clients.size === 0) {
        this.rooms.delete(roomSlug);
      }
    });

    if (this.snapshotProvider) {
      try {
        const snap = await this.snapshotProvider(roomSlug);
        if (snap && ws.readyState === WebSocket.OPEN) {
          const envelope: RoomEventEnvelope = {
            event: 'room.snapshot',
            room_id: snap.roomId,
            version: snap.version,
            timestamp: new Date().toISOString(),
            payload: snap.payload,
          };
          ws.send(JSON.stringify(envelope));
        }
      } catch (err) {
        this.logger.warn(`Failed to send initial snapshot for room ${roomSlug}: ${String(err)}`);
      }
    }
  }

  getListenerCount(roomSlug: string): number {
    return this.rooms.get(roomSlug)?.size ?? 0;
  }

  broadcast<T>(roomSlug: string, envelope: RoomEventEnvelope<T>): void {
    const clients = this.rooms.get(roomSlug);
    if (!clients || clients.size === 0) return;
    const raw = JSON.stringify(envelope);
    for (const client of clients) {
      if (client.readyState === WebSocket.OPEN) {
        client.send(raw);
      }
    }
  }
}
