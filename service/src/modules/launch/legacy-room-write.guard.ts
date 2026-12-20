import {
  CanActivate,
  ExecutionContext,
  GoneException,
  Injectable,
  ServiceUnavailableException,
} from '@nestjs/common';
import type { Request } from 'express';
import { LaunchConfigService } from './launch-config.service';
import { isLegacyRoomApiEnabled } from '../../common/legacy-runtime';

/**
 * Legacy room/private-room write endpoints are closed by default so song
 * requests, mic leases and private rooms cannot bypass launch tokens, flags or
 * quotas. GET/HEAD/OPTIONS stay available for read-only compatibility.
 */
@Injectable()
export class LegacyRoomWriteGuard implements CanActivate {
  constructor(private readonly config: LaunchConfigService) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest<Request>();
    const method = req.method.toUpperCase();
    if (method === 'GET' || method === 'HEAD' || method === 'OPTIONS') return true;

    if (!isLegacyRoomApiEnabled()) {
      throw new GoneException({
        code: 'LEGACY_API_DISABLED',
        message: 'Legacy room API is disabled. Use the launch API (/v1/requests).',
      });
    }

    const path = req.path ?? req.originalUrl ?? '';
    const voiceRelated =
      path.includes('/mic/') ||
      path.startsWith('/api/v1/private-rooms') ||
      path.includes('/private-rooms');
    if (voiceRelated && (await this.config.isVoiceCallKilled())) {
      throw new ServiceUnavailableException({
        code: 'VOICE_CALL_IN_DISABLED',
        message: 'Voice call-in and private rooms are currently disabled by the stop_voice_call_in kill switch.',
      });
    }
    return true;
  }
}
