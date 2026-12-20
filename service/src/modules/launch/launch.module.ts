import { LaunchCdnController } from './launch-cdn.controller';
import { LaunchConfigService } from './launch-config.service';
import { LaunchDbService } from './launch-db.service';
import { LaunchHooksService } from './launch-hooks.service';
import { LaunchInternalController } from './launch-internal.controller';
import { LaunchPublicController } from './launch-public.controller';
import { LaunchRequestService } from './launch-request.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { LaunchUsageService } from './launch-usage.service';
import { GuestAuthService } from './guest-auth.service';

export const LAUNCH_CONTROLLERS = [
  LaunchPublicController,
  LaunchInternalController,
  LaunchCdnController,
];

export const LAUNCH_PROVIDERS = [
  LaunchDbService,
  LaunchConfigService,
  LaunchUsageService,
  GuestAuthService,
  LaunchTimelineService,
  LaunchRequestService,
  LaunchHooksService,
];
