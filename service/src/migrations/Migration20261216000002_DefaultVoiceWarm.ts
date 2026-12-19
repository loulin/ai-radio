import { Migration } from '@mikro-orm/migrations';

export class Migration20261216000002_DefaultVoiceWarm extends Migration {
  override name = 'Migration20261216000002_DefaultVoiceWarm';

  override up(): void | Promise<void> {
    this.addSql(
      `update "stations" set "dj_voice" = '6c3152b1-1d4f-4e49-ade3-09f447712fec' where "dj_voice" = '84f41cc8-f60e-4f3b-9d83-e7c0a7823f27';`,
    );
  }

  override down(): void | Promise<void> {
    this.addSql(
      `update "stations" set "dj_voice" = '84f41cc8-f60e-4f3b-9d83-e7c0a7823f27' where "dj_voice" = '6c3152b1-1d4f-4e49-ade3-09f447712fec';`,
    );
  }
}
