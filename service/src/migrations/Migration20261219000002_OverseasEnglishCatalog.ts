import { Migration } from '@mikro-orm/migrations';

interface CatalogFamily {
  key: string;
  match: string;
  titles: readonly string[];
  captions: readonly string[];
}

function sqlLiteral(value: string): string {
  return `'${value.replace(/'/g, "''")}'`;
}

function sqlTextArray(values: readonly string[]): string {
  return `array[${values.map(sqlLiteral).join(', ')}]::text[]`;
}

/**
 * Overseas launch content normalization. Every available legacy track gets a
 * clean ASCII English title and a one-sentence English caption. Titles vary
 * deterministically by (track_no, id) rank inside a caption template family so
 * a family never collapses into one repeated title. The original `language`
 * value is preserved; only column defaults move to 'en' for new rows.
 */
const CATALOG_FAMILIES: readonly CatalogFamily[] = [
  {
    key: 'battle_anthem',
    match: "t.caption like '激昂战歌%' or t.title like '激昂战歌%'",
    titles: ['Battle Cry Rising'],
    captions: [
      'A high-voltage electronic rock anthem driven by distorted guitar riffs, heavy synth walls, pounding drums, and a rallying chorus.',
    ],
  },
  {
    key: 'birdsong_hollow',
    match: "t.caption like '以王维《鸟鸣涧》为意境%' or t.title = '鸟鸣涧'",
    titles: ['Birdsong Hollow'],
    captions: [
      "A quiet, moonlit piece inspired by Wang Wei's poem, with guqin, bamboo flute, and soft strings echoing through a spring mountain.",
    ],
  },
  {
    key: 'morning_sunlight_folk',
    match: "t.caption like 'Morning sunlight acoustic indie folk%'",
    titles: [
      'Morning Sunlight',
      'Breeze on the Porch',
      'First Light Acoustic',
      'Soft Piano Sunrise',
      'Coffee and Daylight',
      'Curtains in the Breeze',
      'Window Seat Morning',
      'Warm Strings at Dawn',
      'Daybreak on the Porch',
      'Gentle Morning Air',
      'Sunlit Wooden Floor',
      'Breakfast in the Light',
      'A Quiet Early Song',
      'Golden Hour Begins',
    ],
    captions: [
      'Warm acoustic folk for a slow morning, with gentle guitar, soft piano, and a breeze through the window.',
      'A bright indie folk tune about waking up slowly to sunlight, coffee, and a quiet house.',
      'Soft piano and fingerpicked guitar drift through an easy, sunlit morning.',
    ],
  },
  {
    key: 'morning_cafe_guitar',
    match: "t.caption like '清晨微风原声吉他民谣%'",
    titles: [
      'Morning Cafe Guitar',
      'Breeze Through the Door',
      'Open Window Folk',
      'Coffee Shop Sunrise',
      'Bright Morning Strings',
      'Cafe at Daybreak',
      'Soft Guitar Sunrise',
      'Porch Light Morning',
      'Airy Acoustic',
      'First Cup Folk',
      'Morning on the Strings',
      'Daylight Cafe',
      'Waking Up Slowly',
    ],
    captions: [
      'A bright acoustic folk song with clear guitar and a warm cafe mood to open the morning.',
      'Gentle strumming and soft vocals bring the feeling of a cafe door opening onto a breezy morning.',
      'An airy acoustic track about morning light, coffee, and a quiet street waking up.',
    ],
  },
  {
    key: 'morning_indie_pop',
    match: "t.caption like '晨光里的轻快独立流行%'",
    titles: [
      'Morning Electric',
      'Sunroom Pop',
      'Light on the Wall',
      'Up Before the City',
      'Warm Keys Sunrise',
      'Bright Side of Dawn',
      'New Day Radio',
      'First Song of the Day',
      'Window Light Parade',
      'Waking Up Easy',
      'Good Morning Glow',
      'Soft Drums at Seven',
      'Sunny Side Street',
      'Daylight in Stereo',
    ],
    captions: [
      'An upbeat indie pop track with warm electric piano and soft drums, made for a bright start to the day.',
      'Airy vocals and gentle keys turn the first hour of daylight into a small celebration.',
      'A cheerful morning pop song about fresh starts, open windows, and coffee on the go.',
    ],
  },
  {
    key: 'morning_lofi',
    match: "t.caption like '清新晨间 Lo-Fi 纯音乐%'",
    titles: [
      'Lo-Fi Morning',
      'Rhodes at Dawn',
      'Birdsong and Keys',
      'Soft Focus Sunrise',
      'Morning Tape Loop',
      'Porch Lo-Fi',
      'Early Haze',
      'Window Rhythms',
      'Warm Static Morning',
    ],
    captions: [
      'A mellow instrumental lo-fi track with soft Rhodes chords, light vinyl texture, and birdsong in the breeze.',
      'Gentle instrumental morning music built on warm electric piano and a relaxed beat.',
      'A quiet lo-fi instrumental for slow mornings, with Rhodes piano and distant birds.',
    ],
  },
  {
    key: 'afternoon_citypop',
    match: "t.caption like '午后阳光 City Pop%'",
    titles: [
      'Afternoon City Pop',
      'Sunlit Sidewalk',
      'Bassline Boulevard',
      'Slow Walk Downtown',
      'Neon in Daylight',
      'Saturday on the Avenue',
      'Window Shopping',
      'Golden Street Beat',
    ],
    captions: [
      'A breezy City Pop track with groovy bass, clean synths, and the easy pace of an afternoon walk through town.',
      'Bright synth chords and a playful bassline capture the warmth of a sunny city street.',
      'A laid-back City Pop tune about wandering downtown under a warm afternoon sun.',
    ],
  },
  {
    key: 'afternoon_jazz',
    match: "t.caption like '温暖复古爵士流行%'",
    titles: [
      'Cafe Window Jazz',
      'Warm Afternoon',
      'Coffeehouse Swing',
      'Velvet Hour',
      'Corner Table',
      'Soft Brass Sunday',
      'Late Lunch Jazz',
      'Window Seat Swing',
      'Mellow Patisserie',
      'Afternoon in Blue',
      'Tea and Trumpet',
      'Quiet Cafe Rhythm',
      'Golden Cup',
      'Sunday Serenade',
    ],
    captions: [
      'A warm, retro jazz-pop tune with mellow horns and a relaxed groove, like an afternoon by the cafe window.',
      'Smooth jazz-pop colors a quiet afternoon with brushed drums, warm bass, and soft keys.',
      'A gentle, vintage-flavored song for coffee, sunlight, and an unhurried afternoon.',
    ],
  },
  {
    key: 'afternoon_neosoul',
    match: "t.caption like 'Warm afternoon neo-soul groove%'",
    titles: [
      'Warm Afternoon Groove',
      'Rhodes and Leather',
      'Slow Soul Light',
      'Mellow Electric',
      'Sunday Soul',
      'Golden Hour Groove',
      'Velvet Afternoon',
      'Soft Chord Sunday',
      'Late Sun Soul',
      'Easy Like Honey',
      'Warm Room Soul',
      'Quiet Guitar Glow',
      'Honey on the Keys',
    ],
    captions: [
      'A mellow neo-soul groove with warm electric guitar, Rhodes chords, and an unhurried afternoon swing.',
      'Soft soul vocals drift over a relaxed groove built for golden afternoon light.',
      'A smooth neo-soul track about taking it slow, with warm guitar and electric piano.',
    ],
  },
  {
    key: 'afternoon_study',
    match: "t.caption like '轻盈治愈系午后自习器乐%'",
    titles: [
      'Study in Sunlight',
      'Pages and Piano',
      'Afternoon on the Porch',
      'Quiet Library Light',
      'Acoustic Study',
      'Pencil and Paper',
      'Gentle Focus',
      'Slow Notes for Reading',
      'Warm Wooden Desk',
      'Light Through the Window',
      'A Page Turns Slowly',
      'Soft Piano Study',
    ],
    captions: [
      'A gentle instrumental for afternoon study, blending soft acoustic guitar with delicate piano.',
      'Light acoustic guitar and calm piano create a warm, focused backdrop for reading and quiet work.',
      'A soothing instrumental study track with fingerpicked guitar and soft piano.',
    ],
  },
  {
    key: 'other_generic',
    match:
      "t.title ~ '[^[:ascii:]]' or t.caption ~ '[^[:ascii:]]' or t.title ~ '#' or t.caption ~ '#' or t.title ~ '（' or t.caption ~ '（'",
    titles: [
      'Quiet Afterglow',
      'Evening Window',
      'Slow Morning Light',
      'Paper Lanterns',
      'Warm Static',
      'Streetlight Rain',
      'Gentle Current',
      'Old Cassette Days',
      'Late Train Home',
      'Soft Horizon',
      'Sunday Window',
      'Neon Puddles',
      'A Quiet Corner',
      'Golden Afternoon',
      'Distant Radio',
      'Night Bus Home',
      'Open Pages',
      'Warm Cup',
      'Silver Morning',
      'Corner Cafe',
      'Slow Tide',
      'Rain on Glass',
      'Last Song Tonight',
      'Still Awake',
    ],
    captions: [
      'A warm, easygoing station track for quiet hours and a slower pace.',
      'Soft melodies and gentle rhythm drift through the room like late evening light.',
      'A calm, melodic piece made for listening closely or letting the day unwind.',
    ],
  },
];

export class Migration20261219000002_OverseasEnglishCatalog extends Migration {
  override name = 'Migration20261219000002_OverseasEnglishCatalog';

  override up(): void | Promise<void> {
    this.addSql(`alter table "tracks" alter column "language" set default 'en';`);
    this.addSql(`alter table "song_requests" alter column "language" set default 'en';`);

    const classifyCases = CATALOG_FAMILIES.map(
      (family) => `when (${family.match}) then ${sqlLiteral(family.key)}`,
    ).join('\n        ');
    const titleCases = CATALOG_FAMILIES.map(
      (family) =>
        `when ${sqlLiteral(family.key)} then (${sqlTextArray(family.titles)})[((rn - 1) % ${family.titles.length} + 1)::int]`,
    ).join('\n        ');
    const captionCases = CATALOG_FAMILIES.map(
      (family) =>
        `when ${sqlLiteral(family.key)} then (${sqlTextArray(family.captions)})[((rn - 1) % ${family.captions.length} + 1)::int]`,
    ).join('\n        ');

    this.addSql(`
      with classified as (
        select t.id, t.track_no, t.title as old_title, t.caption as old_caption,
          case
        ${classifyCases}
          end as family
        from "tracks" t
        where t.audio_status = 'available'
      ),
      ranked as (
        select id, track_no, old_title, old_caption, family,
          row_number() over (partition by family order by track_no, id) as rn
        from classified
        where family is not null
      ),
      mapped as (
        select id,
          case family
        ${titleCases}
          end as new_title,
          case family
        ${captionCases}
          end as new_caption
        from ranked
      )
      update "tracks" t
      set "title" = m.new_title,
          "caption" = m.new_caption,
          "updated_at" = now()
      from mapped m
      where t.id = m.id
        and (t.title is distinct from m.new_title or t.caption is distinct from m.new_caption);
    `);
  }

  override down(): void | Promise<void> {
    // Content normalization is intentionally not reverted to Chinese/noisy copy.
    this.addSql(`alter table "song_requests" alter column "language" set default 'zh';`);
    this.addSql(`alter table "tracks" alter column "language" set default 'zh';`);
  }
}
