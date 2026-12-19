import {
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  Param,
  Post,
  Query,
  Req,
  Res,
} from '@nestjs/common';
import type { Request, Response } from 'express';
import { GuestAuthService } from './guest-auth.service';
import { LaunchConfigService } from './launch-config.service';
import { LaunchRequestService } from './launch-request.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { computeConfigEtag, ifNoneMatchMatches } from './launch-config';
import type {
  LaunchLibraryItem,
  LaunchNowResponse,
  LaunchRequestResponse,
} from './launch.types';

@Controller('v1')
export class LaunchPublicController {
  constructor(
    private readonly config: LaunchConfigService,
    private readonly auth: GuestAuthService,
    private readonly timeline: LaunchTimelineService,
    private readonly requests: LaunchRequestService,
  ) {}

  @Get('config')
  async getConfig(@Req() req: Request, @Res() res: Response): Promise<void> {
    const config = await this.config.getConfigResponse();
    const etag = computeConfigEtag(config);
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('ETag', etag);
    if (ifNoneMatchMatches(req.headers['if-none-match'], etag)) {
      res.status(304).end();
      return;
    }
    res.status(200).type('application/json').send(JSON.stringify(config));
  }

  @Post('session')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  async createSession(
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
    @Body() body: unknown,
  ): Promise<{ schema_version: 1; token_id: string; expires_at: string; guest_token?: string }> {
    const issued = await this.auth.issueSession(req, body);
    res.setHeader('Set-Cookie', issued.setCookie);
    return issued.body;
  }

  @Get('station/now')
  @Header('Cache-Control', 'no-store')
  getNow(): Promise<LaunchNowResponse> {
    return this.timeline.getNow();
  }

  @Get('tracks/:id')
  @Header('Cache-Control', 'no-store')
  getTrack(@Param('id') id: string): Promise<{ schema_version: 1; track: LaunchLibraryItem }> {
    return this.requests.getPublicTrack(id);
  }

  @Get('library')
  @Header('Cache-Control', 'no-store')
  getLibrary(
    @Query('q') q?: string,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
  ): Promise<{ items: LaunchLibraryItem[]; total: number }> {
    return this.requests.listLibrary({ q, limit, offset });
  }

  @Post('requests')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  createRequest(
    @Req() req: Request,
    @Body() body: unknown,
  ): Promise<LaunchRequestResponse> {
    const guest = this.auth.requireGuest(req);
    return this.requests.createRequest(req, guest, body);
  }

  @Get('requests/:id')
  @Header('Cache-Control', 'no-store')
  getRequest(@Req() req: Request, @Param('id') id: string): Promise<LaunchRequestResponse> {
    const guest = this.auth.requireGuest(req);
    return this.requests.getRequest(guest, id);
  }

  @Post('report')
  @HttpCode(201)
  @Header('Cache-Control', 'no-store')
  createReport(
    @Req() req: Request,
    @Body() body: unknown,
  ): Promise<{ id: string; status: 'received'; created_at: string }> {
    return this.requests.createReport(req, body);
  }
}
