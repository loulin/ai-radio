declare module 'pg' {
  export interface QueryResult<R = unknown> {
    rows: R[];
    rowCount: number | null;
  }

  export interface Queryable {
    query<R = unknown>(text: string, params?: unknown[]): Promise<QueryResult<R>>;
  }

  export interface PoolClient extends Queryable {
    release(err?: Error | boolean): void;
  }

  export interface PoolConfig {
    host?: string;
    port?: number;
    user?: string;
    password?: string;
    database?: string;
    max?: number;
  }

  export class Pool implements Queryable {
    constructor(config?: PoolConfig);
    query<R = unknown>(text: string, params?: unknown[]): Promise<QueryResult<R>>;
    connect(): Promise<PoolClient>;
    end(): Promise<void>;
    on(event: string, listener: (...args: unknown[]) => void): this;
  }
}
