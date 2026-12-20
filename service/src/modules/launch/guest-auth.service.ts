import {
  HttpException,
  Injectable,
  UnauthorizedException,
  UnprocessableEntityException,
} from '@nestjs/common';
import type { Request } from 'express';
import {
  COUNTER_SCOPES,
  SESSION_ISSUE_LIMIT_PER_IP_PER_DAY,
} from './launch-counters';
import { LaunchUsageService } from './launch-usage.service';
import {
  buildSessionCookie,
  createGuestToken,
  extractGuestToken,
  getGuestTokenSecret,
  hashClientIp,
  isSecureRequest,
  normalizeClientIp,
  utcDayKey,
  verifyGuestToken,
} from './guest-token';
import { parseSessionBody } from './launch-validation';

export interface AuthenticatedGuest {
  tokenId: string;
  token: string;
}

@Injectable()
export class GuestAuthService {
  constructor(private readonly usage: LaunchUsageService) {}

  getClientIp(req: Request): string {
    return normalizeClientIp(req.ip ?? req.socket?.remoteAddress ?? null);
  }

  async hashIpForScope(req: Request, scope: string, nowMs: number = Date.now()): Promise<string> {
    return hashClientIp(this.getClientIp(req), getGuestTokenSecret(), utcDayKey(nowMs), scope);
  }

  private verify(token: string, nowMs: number): string {
    const verdict = verifyGuestToken(token, getGuestTokenSecret(), nowMs);
    if (!verdict.valid) {
      if (verdict.code === 'GUEST_TOKEN_EXPIRED') {
        throw new UnauthorizedException({
          code: 'GUEST_TOKEN_EXPIRED',
          message: 'Guest token has expired. Call POST /v1/session to get a new one.',
        });
      }
      throw new UnauthorizedException({
        code: 'INVALID_GUEST_TOKEN',
        message: 'Guest token is invalid.',
      });
    }
    return verdict.payload.sub;
  }

  requireGuest(req: Request, nowMs: number = Date.now()): AuthenticatedGuest {
    const extracted = extractGuestToken({
      authorization: req.header('authorization') ?? undefined,
      cookie: req.header('cookie') ?? undefined,
    });
    if (!extracted.token) {
      throw new UnauthorizedException({
        code: 'GUEST_TOKEN_REQUIRED',
        message: 'A guest token is required. Call POST /v1/session first.',
      });
    }
    const tokenId = this.verify(extracted.token, nowMs);
    return { tokenId, token: extracted.token };
  }

  optionalGuest(req: Request, nowMs: number = Date.now()): { tokenId: string | null } {
    const extracted = extractGuestToken({
      authorization: req.header('authorization') ?? undefined,
      cookie: req.header('cookie') ?? undefined,
    });
    if (!extracted.token) return { tokenId: null };
    const verdict = verifyGuestToken(extracted.token, getGuestTokenSecret(), nowMs);
    return { tokenId: verdict.valid ? verdict.payload.sub : null };
  }

  async issueSession(
    req: Request,
    rawBody: unknown,
    nowMs: number = Date.now(),
  ): Promise<{
    body: { schema_version: 1; token_id: string; expires_at: string; guest_token?: string };
    setCookie: string;
  }> {
    const parsed = parseSessionBody(rawBody);
    if (!parsed.ok) {
      throw new UnprocessableEntityException({ code: parsed.code, message: parsed.message });
    }
    const ipHash = await this.hashIpForScope(req, 'session', nowMs);
    const limit = await this.usage.consume(
      COUNTER_SCOPES.sessionIssue,
      ipHash,
      SESSION_ISSUE_LIMIT_PER_IP_PER_DAY,
      nowMs,
    );
    if (!limit.allowed) {
      throw new HttpException(
        {
          code: 'SESSION_RATE_LIMITED',
          message: 'Too many guest sessions issued from this network today. Please try again tomorrow.',
        },
        429,
      );
    }
    const created = createGuestToken({ secret: getGuestTokenSecret(), nowMs });
    const secure = isSecureRequest({
      encrypted: req.secure,
    });
    const setCookie = buildSessionCookie(created.token, { secure });
    const clientKind = (req.header('x-radio-client') ?? '').trim().toLowerCase();
    if (clientKind === 'web') {
      return {
        body: {
          schema_version: 1,
          token_id: created.tokenId,
          expires_at: created.expiresAt,
        },
        setCookie,
      };
    }
    return {
      body: {
        schema_version: 1,
        guest_token: created.token,
        token_id: created.tokenId,
        expires_at: created.expiresAt,
      },
      setCookie,
    };
  }
}
