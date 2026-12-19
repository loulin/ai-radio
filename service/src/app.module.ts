import { Controller, Get, Module } from '@nestjs/common';
import { ConfigModule } from '@nestjs/config';
import { DatabaseModule } from './database/database.module';
import { RoomRealtimeGateway } from './modules/realtime/room-realtime.gateway';
import { MediaWorkerClient } from './modules/director/infrastructure/media-worker.client';
import { TrackCatalogService } from './modules/catalog/track-catalog.service';
import { RadioDirectorService } from './modules/director/radio-director.service';
import { PrivateRoomsController, RadioPublicController } from './modules/station/radio-public.controller';
import { LiveBridgeInternalController } from './modules/live-bridge/live-bridge.controller';
import { LAUNCH_CONTROLLERS, LAUNCH_PROVIDERS } from './modules/launch/launch.module';

@Controller()
class HealthController {
  @Get('health')
  health() {
    return { status: 'ok', service: 'ai-radio-control-plane' };
  }
}

@Module({
  imports: [
    ConfigModule.forRoot({ isGlobal: true }),
    DatabaseModule,
  ],
  controllers: [
    HealthController,
    RadioPublicController,
    PrivateRoomsController,
    LiveBridgeInternalController,
    ...LAUNCH_CONTROLLERS,
  ],
  providers: [
    RoomRealtimeGateway,
    MediaWorkerClient,
    TrackCatalogService,
    RadioDirectorService,
    ...LAUNCH_PROVIDERS,
  ],
})
export class AppModule {}
