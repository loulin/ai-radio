export const SESSION_ISSUE_LIMIT_PER_IP_PER_DAY = 30;
export const REQUEST_LIMIT_PER_IP_PER_DAY = 20;
export const REPORT_LIMIT_PER_IP_PER_DAY = 20;

export const COUNTER_SCOPES = {
  sessionIssue: 'session_issue',
  requestIp: 'request_ip',
  reportIp: 'report_ip',
  tokenTextRequest: 'token_text_request',
  tokenLiveGeneration: 'token_live_generation',
  globalLiveGeneration: 'global_live_generation',
} as const;

export interface CounterAttempt {
  allowed: boolean;
  /** Count including this attempt when allowed, otherwise the unchanged count. */
  count: number;
}

/** Pure mirror of the SQL conditional-increment counter semantics. */
export function attemptCounter(currentCount: number, limit: number): CounterAttempt {
  const safeCurrent = Number.isFinite(currentCount) && currentCount > 0 ? Math.floor(currentCount) : 0;
  const safeLimit = Number.isFinite(limit) && limit > 0 ? Math.floor(limit) : 0;
  if (safeCurrent < safeLimit) {
    return { allowed: true, count: safeCurrent + 1 };
  }
  return { allowed: false, count: safeCurrent };
}

/** Rolling back a reservation never drops a counter below zero. */
export function releaseCounter(currentCount: number): number {
  return Math.max(0, Math.floor(currentCount) - 1);
}
