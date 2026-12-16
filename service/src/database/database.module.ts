import { Global, Inject, Module, OnApplicationShutdown } from '@nestjs/common';
import { EntityManager, MikroORM } from '@mikro-orm/postgresql';
import { buildMikroOrmConfig } from './mikro-orm.config';

/**
 * Minimal, single-instance MikroORM module for this service.
 *
 * The official `@mikro-orm/nestjs` adapter currently resolves its own copy of
 * `@nestjs/core` in this pnpm workspace, so Nest cannot satisfy its
 * `ModuleRef` dependency (two class identities). This service only needs the
 * ORM lifecycle and a PostgreSQL `EntityManager`; repositories are not used.
 * Keeping the module local avoids that peer-variant trap and works with the
 * latest NestJS/MikroORM versions.
 */
@Global()
@Module({
  providers: [
    {
      provide: MikroORM,
      useFactory: async (): Promise<MikroORM> => MikroORM.init(buildMikroOrmConfig()),
    },
    {
      provide: EntityManager,
      useFactory: (orm: MikroORM): EntityManager => orm.em,
      inject: [MikroORM],
    },
  ],
  exports: [MikroORM, EntityManager],
})
export class DatabaseModule implements OnApplicationShutdown {
  constructor(@Inject(MikroORM) private readonly orm: MikroORM) {}

  async onApplicationShutdown(): Promise<void> {
    await this.orm.close();
  }
}
