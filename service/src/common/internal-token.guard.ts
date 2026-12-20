import {
  CanActivate,
  ExecutionContext,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import type { Request } from 'express';
import crypto from 'node:crypto';
import { resolveInternalToken } from './runtime-secrets';

@Injectable()
export class InternalTokenGuard implements CanActivate {
  canActivate(context: ExecutionContext): boolean {
    const expected = resolveInternalToken();
    const req = context.switchToHttp().getRequest<Request>();
    const token = req.header('x-internal-token');
    const providedDigest = crypto.createHash('sha256').update(token ?? '').digest();
    const expectedDigest = crypto.createHash('sha256').update(expected).digest();
    if (!token || !crypto.timingSafeEqual(providedDigest, expectedDigest)) {
      throw new UnauthorizedException({
        code: 'INVALID_INTERNAL_TOKEN',
        message: 'Invalid or missing X-Internal-Token header',
      });
    }
    return true;
  }
}
