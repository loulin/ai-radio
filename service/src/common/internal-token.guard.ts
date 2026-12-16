import {
  CanActivate,
  ExecutionContext,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import type { Request } from 'express';

@Injectable()
export class InternalTokenGuard implements CanActivate {
  canActivate(context: ExecutionContext): boolean {
    const expected = process.env.INTERNAL_TOKEN ?? 'ai-radio-local-internal-token';
    const req = context.switchToHttp().getRequest<Request>();
    const token = req.header('x-internal-token');
    if (!token || token !== expected) {
      throw new UnauthorizedException({
        code: 'INVALID_INTERNAL_TOKEN',
        message: 'Invalid or missing X-Internal-Token header',
      });
    }
    return true;
  }
}
