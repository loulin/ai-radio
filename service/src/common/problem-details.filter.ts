import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  HttpStatus,
  Logger,
} from '@nestjs/common';
import type { Request, Response } from 'express';

export interface ProblemDetails {
  type: string;
  title: string;
  status: number;
  detail: string;
  instance: string;
  code?: string;
}

@Catch()
export class ProblemDetailsFilter implements ExceptionFilter {
  private readonly logger = new Logger(ProblemDetailsFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
    const ctx = host.switchToHttp();
    const response = ctx.getResponse<Response>();
    const request = ctx.getRequest<Request>();

    let status = HttpStatus.INTERNAL_SERVER_ERROR;
    let title = 'Internal Server Error';
    let detail = 'Unexpected server error';
    let code: string | undefined;

    if (exception instanceof HttpException) {
      status = exception.getStatus();
      const body = exception.getResponse();
      if (typeof body === 'string') {
        detail = body;
      } else if (typeof body === 'object' && body !== null) {
        const record = body as Record<string, unknown>;
        const msg = record.message;
        detail = Array.isArray(msg)
          ? msg.map(String).join('; ')
          : typeof msg === 'string'
            ? msg
            : exception.message;
        if (typeof record.error === 'string') {
          title = record.error;
        }
        if (typeof record.code === 'string') {
          code = record.code;
        }
      }
      if (title === 'Internal Server Error') {
        title = HttpStatus[status] ?? 'Error';
      }
    } else if (exception instanceof Error) {
      const pgCode = (exception as { code?: string }).code;
      if (pgCode === '23505') {
        status = HttpStatus.CONFLICT;
        title = 'Conflict';
        code = 'UNIQUE_CONFLICT';
        detail = 'Resource conflict or duplicate active request';
      } else if (pgCode === '22P02') {
        status = HttpStatus.BAD_REQUEST;
        title = 'Bad Request';
        code = 'INVALID_IDENTIFIER';
        detail = 'Invalid identifier syntax';
      } else {
        this.logger.error(
          `Unhandled ${exception.name}: ${exception.message}`,
          exception.stack,
        );
      }
    } else {
      this.logger.error(`Unhandled non-Error exception: ${String(exception)}`);
    }

    const problem: ProblemDetails = {
      type: `urn:ai-radio:problem:${code ?? status}`,
      title,
      status,
      detail,
      instance: request.originalUrl,
      ...(code ? { code } : {}),
    };

    response
      .status(status)
      .setHeader('Content-Type', 'application/problem+json; charset=utf-8')
      .json(problem);
  }
}
