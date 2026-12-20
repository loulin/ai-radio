jest.mock('@nestjs/common', () => {
  class HttpException extends Error {}
  class Logger {
    error(): void {}
  }
  return {
    HttpException,
    HttpStatus: { INTERNAL_SERVER_ERROR: 500 },
    Logger,
    Catch: () => () => undefined,
  };
});
import type { ArgumentsHost } from '@nestjs/common';
import { Logger } from '@nestjs/common';
import { ProblemDetailsFilter } from './problem-details.filter';

describe('ProblemDetailsFilter', () => {
  it('returns a generic 500 detail and logs the internal error server-side', () => {
    const logSpy = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const response = {
      status: jest.fn().mockReturnThis(),
      setHeader: jest.fn().mockReturnThis(),
      json: jest.fn(),
    };
    const request = { originalUrl: '/v1/requests' };
    const host = {
      switchToHttp: () => ({
        getResponse: () => response,
        getRequest: () => request,
      }),
    } as unknown as ArgumentsHost;

    new ProblemDetailsFilter().catch(
      new Error('relation launch_internal_secret_table does not exist'),
      host,
    );

    expect(response.status).toHaveBeenCalledWith(500);
    expect(response.json).toHaveBeenCalledWith(
      expect.objectContaining({ status: 500, detail: 'Unexpected server error' }),
    );
    expect(JSON.stringify(response.json.mock.calls[0]?.[0])).not.toContain('launch_internal_secret_table');
    expect(logSpy).toHaveBeenCalled();
    logSpy.mockRestore();
  });
});
