import { Migration } from '@mikro-orm/migrations';

export class Migration20261216000003_HostNameWarm extends Migration {
  override name = 'Migration20261216000003_HostNameWarm';

  override up(): void | Promise<void> {
    this.addSql(
      `update "stations" set "dj_persona" = replace("dj_persona", '你是奈芙尔，', '你是暖暖，') where "dj_persona" like '你是奈芙尔，%';`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql(
      `update "stations" set "dj_persona" = replace("dj_persona", '你是暖暖，', '你是奈芙尔，') where "dj_persona" like '你是暖暖，%';`,
    );
  }
}
