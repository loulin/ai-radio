export interface MatchableTrack {
  id: string;
  trackNo: number;
  title: string;
  caption: string;
  tags: string[];
  vocalStyle: string | null;
  language: string;
  lastPlayedAt: string | null;
  playCount: number;
}

export interface RankedMatch<T extends MatchableTrack> {
  track: T;
  score: number;
}

export interface SimilarTrackOptions {
  /** Tracks already queued/on air: still returned only if fewer preferred candidates exist. */
  excludeIds?: Iterable<string>;
  limit?: number;
}

const CJK_CHAR_RE = /[\u3400-\u9fff\uf900-\ufaff]/;
const CJK_RUN_RE = /[\u3400-\u9fff\uf900-\ufaff]+/g;

function normalize(value: string): string {
  return value.normalize('NFKC').toLowerCase();
}

/** Case/accent/punctuation tolerant normalization used by semantic matching. */
function fold(value: string): string {
  return normalize(value)
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '');
}

function containsCjk(value: string): boolean {
  return CJK_CHAR_RE.test(value);
}

function tokenize(value: string): string[] {
  return fold(value).match(/[a-z0-9]+/g) ?? [];
}

function compareNullsFirst(a: string | null, b: string | null): number {
  if (a === b) return 0;
  if (a === null) return -1;
  if (b === null) return 1;
  return a < b ? -1 : 1;
}

export function compareTrackRotation<T extends MatchableTrack>(a: T, b: T): number {
  return (
    compareNullsFirst(a.lastPlayedAt, b.lastPlayedAt) ||
    a.playCount - b.playCount ||
    a.trackNo - b.trackNo ||
    (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
  );
}

/**
 * Extracts searchable terms from a listener prompt:
 * - Latin/digit tokens of length >= 2 (e.g. "lofi", "synthwave", "80s")
 * - CJK runs: sliding bigrams (single-character runs stay unigrams)
 */
export function extractMatchTerms(query: string): string[] {
  const normalized = normalize(query);
  const terms = new Set<string>();
  for (const token of normalized.match(/[a-z0-9]+/g) ?? []) {
    if (token.length >= 2) terms.add(token);
  }
  for (const run of normalized.match(CJK_RUN_RE) ?? []) {
    const chars = [...run];
    if (chars.length === 1) {
      terms.add(chars[0]);
    } else {
      for (let i = 0; i < chars.length - 1; i += 1) {
        terms.add(chars[i] + chars[i + 1]);
      }
    }
  }
  return [...terms];
}

/** English function words and generic request words carry no musical signal. */
const STOPWORDS = new Set<string>([
  'a', 'an', 'the', 'and', 'or', 'but', 'nor', 'so', 'yet', 'for', 'of', 'to', 'in', 'on', 'at',
  'by', 'with', 'from', 'as', 'into', 'onto', 'over', 'under', 'above', 'below', 'between',
  'through', 'during', 'before', 'after', 'again', 'further', 'once', 'while', 'both', 'each',
  'few', 'other', 'others', 'such', 'only', 'own', 'same', 'too', 'also', 'not', 'no', 'yes',
  'is', 'am', 'are', 'was', 'were', 'be', 'been', 'being', 'being', 'have', 'has', 'had',
  'having', 'do', 'does', 'did', 'done', 'doing', 'will', 'would', 'shall', 'should', 'can',
  'could', 'may', 'might', 'must', 'i', 'im', 'ive', 'id', 'me', 'my', 'mine', 'myself', 'we',
  'us', 'our', 'ours', 'you', 'your', 'yours', 'youre', 'he', 'him', 'his', 'she', 'her',
  'hers', 'it', 'its', 'they', 'them', 'their', 'theirs', 'this', 'that', 'these', 'those',
  'there', 'here', 'what', 'which', 'who', 'whom', 'whose', 'when', 'where', 'why', 'how',
  'whether', 'if', 'then', 'than', 'some', 'any', 'anything', 'something', 'everything',
  'nothing', 'all', 'more', 'most', 'less', 'least', 'much', 'many', 'very', 'just', 'really',
  'too', 'please', 'pls', 'plz', 'want', 'wanna', 'need', 'needs', 'like', 'feel', 'feels',
  'feeling', 'mood', 'moods', 'vibe', 'vibes', 'style', 'styled', 'kind', 'kinda', 'sort',
  'sorta', 'type', 'sound', 'sounds', 'sounding', 'make', 'makes', 'making', 'create', 'give',
  'gimme', 'let', 'lets', 'song', 'songs', 'music', 'musical', 'track', 'tracks', 'tune',
  'tunes', 'piece', 'pieces', 'playlist', 'mix', 'play', 'playing', 'listen', 'listening',
  'hear', 'hearing', 'request', 'requests', 'requesting', 'something', 'stuff', 'thing',
  'things', 'one', 'ones', 'about', 'around', 'roughly', 'something', 'new', 'freshly',
  'don', 'doesn', 'didn', 'isn', 'aren', 'wasn', 'weren', 'haven', 'hasn', 'hadn', 'wouldn',
  'couldn', 'shouldn', 'won', 'cant', 'cannot', 's', 't', 've', 're', 'll', 'd', 'm',
]);

interface SemanticConcept {
  id: string;
  terms: readonly string[];
}

/**
 * Controlled-vocabulary thesaurus. Every group is a set of interchangeable
 * query/track expressions: a listener using any word in the group also matches
 * the other words in the same group. Keep terms specific to music, mood,
 * activities and scenes; do not add generic request words.
 */
const SEMANTIC_CONCEPTS: readonly SemanticConcept[] = [
  {
    id: 'chill',
    terms: ['chill', 'chilled', 'chillout', 'chillhop', 'relax', 'relaxed', 'relaxing', 'calm', 'calming', 'mellow', 'laid-back', 'laid back', 'easygoing', 'easy listening', 'soft', 'gentle', 'peaceful', 'serene', 'tranquil', 'soothe', 'soothing', 'unwind', 'low-key', 'lowkey', 'downtempo', 'restful'],
  },
  {
    id: 'energetic',
    terms: ['energetic', 'energy', 'upbeat', 'lively', 'punchy', 'fast', 'intense', 'powerful', 'vigorous', 'hype', 'exciting', 'motivating', 'motivational', 'pumped', 'high energy', 'high-energy', 'workout', 'gym', 'exercise', 'exercising', 'training', 'running', 'jogging', 'fitness', 'cardio', 'sports', 'sport', 'lifting', 'anthemic'],
  },
  {
    id: 'happy',
    terms: ['happy', 'happiness', 'joy', 'joyful', 'joyous', 'euphoric', 'cheerful', 'cheery', 'bright', 'sunny', 'fun', 'funny', 'playful', 'optimistic', 'hopeful', 'hope', 'uplifting', 'positive', 'good vibes', 'smile', 'feel-good', 'feel good', 'lighthearted'],
  },
  {
    id: 'sad',
    terms: ['sad', 'sadness', 'melancholy', 'melancholic', 'sorrow', 'sorrowful', 'heartbreak', 'heartbroken', 'lonely', 'loneliness', 'tearful', 'crying', 'somber', 'gloomy', 'blue', 'wistful', 'regret', 'tragic', 'bittersweet'],
  },
  {
    id: 'romantic',
    terms: ['romantic', 'romance', 'love', 'loving', 'valentine', 'valentines', 'tender', 'sweet', 'intimate', 'date night', 'affection', 'crush', 'heartfelt'],
  },
  {
    id: 'dreamy',
    terms: ['dream', 'dreams', 'dreamy', 'dreaming', 'whimsical', 'shoegaze', 'ethereal', 'hazy', 'floating', 'celestial', 'magical', 'fantasy', 'fairy', 'mystical', 'otherworldly', 'surreal'],
  },
  {
    id: 'cozy',
    terms: ['cozy', 'cosy', 'comfort', 'comforting', 'warm', 'warmth', 'homely', 'friendly', 'candlelit', 'fireplace'],
  },
  {
    id: 'dark',
    terms: ['dark', 'moody', 'brooding', 'mysterious', 'tense', 'eerie', 'haunting', 'ominous', 'noir', 'gritty'],
  },
  {
    id: 'nostalgic',
    terms: ['nostalgic', 'nostalgia', 'retro', 'vintage', 'old school', 'old-school', 'classic', 'classics', 'memories', 'memory', 'throwback', 'y2k', '80s', '90s', 'eighties', 'nineties', 'seventies', '70s'],
  },
  {
    id: 'hopeful',
    terms: ['inspiring', 'inspiration', 'hopeful', 'empowering', 'triumphant', 'victory', 'heroic', 'aspiring'],
  },
  {
    id: 'folk',
    terms: ['folk', 'acoustic', 'singer-songwriter', 'singer songwriter', 'campfire', 'americana', 'bluegrass', 'fingerpicked', 'fingerpicking', 'strumming', 'strummed', 'indie folk'],
  },
  {
    id: 'rock',
    terms: ['rock', 'rocking', 'indie', 'post rock', 'post-rock', 'guitar', 'guitars', 'riff', 'riffs', 'anthem', 'alternative', 'indie rock', 'punk rock', 'hard rock', 'electric guitar', 'distorted'],
  },
  {
    id: 'pop',
    terms: ['pop', 'catchy', 'indie pop', 'synth pop', 'synth-pop', 'kpop', 'k-pop', 'jpop', 'j-pop', 'melodic pop', 'chart topping'],
  },
  {
    id: 'jazz',
    terms: ['jazz', 'jazzy', 'swing', 'bebop', 'lounge', 'sax', 'saxophone', 'smoky', 'bossa nova', 'bossa', 'improvisation'],
  },
  {
    id: 'electronic',
    terms: ['electronic', 'electronica', 'electropop', 'future bass', 'trip hop', 'trip-hop', 'tropical house', 'synth', 'synths', 'synthesizer', 'synthpop', 'synth-pop', 'edm', 'house', 'techno', 'trance', 'electro', 'dance', 'club', 'rave', 'arpeggio', 'arpeggios', 'bassline'],
  },
  {
    id: 'synthwave',
    terms: ['synthwave', 'retrowave', 'outrun', 'vaporwave', 'neon', '80s synth', 'retro electronic'],
  },
  {
    id: 'ambient',
    terms: ['ambient', 'atmospheric', 'atmosphere', 'drone', 'soundscape', 'meditation', 'meditative', 'yoga', 'mindfulness', 'spa', 'healing', 'binaural', 'new age', 'spacious', 'slow pads'],
  },
  {
    id: 'hiphop',
    terms: ['hip hop', 'hip-hop', 'hiphop', 'afrobeats', 'afrobeat', 'amapiano', 'rap', 'rapping', 'rapper', 'trap', 'boom bap', 'boom-bap', 'freestyle', 'beats', 'beat', 'groove', 'groovy', 'funk', 'funky'],
  },
  {
    id: 'soul',
    terms: ['soul', 'soulful', 'gospel', 'motown', 'rhythm and blues', 'r&b', 'rnb', 'neo soul', 'neo-soul'],
  },
  {
    id: 'blues',
    terms: ['blues', 'bluesy', 'delta blues', 'slide guitar', 'harmonica', 'blues harp'],
  },
  {
    id: 'country',
    terms: ['country', 'western', 'hillbilly', 'nashville', 'banjo', 'fiddle', 'steel guitar', 'twang'],
  },
  {
    id: 'classical',
    terms: ['classical', 'orchestra', 'orchestral', 'cinematic', 'symphony', 'symphonic', 'baroque', 'concerto', 'chamber', 'opera', 'string quartet', 'violin', 'cello', 'strings'],
  },
  {
    id: 'cinematic',
    terms: ['cinematic', 'orchestral', 'orchestra', 'soundtrack', 'film', 'movie', 'epic', 'trailer', 'score', 'dramatic', 'blockbuster', 'adventure', 'swelling strings'],
  },
  {
    id: 'reggae',
    terms: ['reggae', 'dub', 'ska', 'island', 'tropical', 'offbeat'],
  },
  {
    id: 'latin',
    terms: ['latin', 'reggaeton', 'salsa', 'samba', 'flamenco', 'tango', 'spanish guitar', 'mexican', 'brazilian', 'percussion'],
  },
  {
    id: 'metal',
    terms: ['metal', 'heavy metal', 'hardcore', 'screamo', 'thrash', 'death metal', 'double kick', 'screaming'],
  },
  {
    id: 'punk',
    terms: ['punk', 'punk rock', 'grunge', 'garage', 'raw guitars'],
  },
  {
    id: 'traditional',
    terms: ['chinese traditional', 'guqin', 'guzheng', 'erhu', 'pipa', 'dizi', 'bamboo flute', 'oriental', 'eastern', 'asian', 'zen', 'tea house', 'wuxia', 'ancient', 'poem', 'mountain'],
  },
  {
    id: 'japanese',
    terms: ['japanese', 'j-pop', 'jpop', 'city pop', 'citypop', 'anime', 'koto', 'shakuhachi', 'tokyo', 'kawaii'],
  },
  {
    id: 'korean',
    terms: ['korean', 'k-pop', 'kpop', 'seoul'],
  },
  {
    id: 'indian',
    terms: ['indian', 'sitar', 'tabla', 'raga', 'bollywood', 'hindi'],
  },
  {
    id: 'celtic',
    terms: ['celtic', 'irish', 'scottish', 'bagpipes'],
  },
  {
    id: 'piano',
    terms: ['piano', 'pianos', 'keys', 'keyboard', 'keyboards', 'rhodes', 'electric piano', 'grand piano', 'upright piano'],
  },
  {
    id: 'guitar',
    terms: ['guitar', 'guitars', 'acoustic guitar', 'electric guitar', 'strumming', 'fingerpicked', 'ukulele', 'mandolin'],
  },
  {
    id: 'strings',
    terms: ['strings', 'violin', 'violins', 'cello', 'viola', 'harp', 'quartet'],
  },
  {
    id: 'drums',
    terms: ['drum', 'drums', 'drumming', 'percussion', 'beat', 'beats', 'rhythm', 'kick', 'snare', 'breakbeat'],
  },
  {
    id: 'bass',
    terms: ['bass', 'bassline', 'bass guitar', 'sub bass'],
  },
  {
    id: 'flute',
    terms: ['flute', 'flutes', 'bamboo flute', 'piccolo', 'dizi'],
  },
  {
    id: 'sax',
    terms: ['sax', 'saxophone', 'horn', 'horns', 'brass', 'trumpet', 'trombone'],
  },
  {
    id: 'organ',
    terms: ['organ', 'church organ', 'synth organ'],
  },
  {
    id: 'instrumental',
    terms: ['instrumental', 'instrumentals', 'instrumental music', 'no vocals', 'no vocal', 'without vocals', 'without singing', 'no lyrics', 'without lyrics', 'music only', 'voiceless', 'non-vocal', 'karaoke', 'backing track'],
  },
  {
    id: 'vocals',
    terms: ['vocal', 'vocals', 'voice', 'voices', 'singer', 'singing', 'lyrics', 'ballad', 'duet'],
  },
  {
    id: 'femalevocal',
    terms: ['female', 'woman', 'women', 'girl', 'feminine', 'female singer', 'female vocal', 'female vocals', 'female voice'],
  },
  {
    id: 'malevocal',
    terms: ['male', 'man', 'men', 'boy', 'masculine', 'male singer', 'male vocal', 'male vocals', 'male voice'],
  },
  {
    id: 'choir',
    terms: ['choir', 'choral', 'chorus', 'group vocals', 'harmonies'],
  },
  {
    id: 'whisper',
    terms: ['whisper', 'whispered', 'whispering', 'breathy', 'soft vocal'],
  },
  {
    id: 'morning',
    terms: ['morning', 'sunrise', 'dawn', 'daybreak', 'wake up', 'waking up', 'breakfast', 'sunlit', 'sunlight'],
  },
  {
    id: 'coffee',
    terms: ['coffee', 'cafe', 'café', 'coffee shop', 'coffeehouse', 'espresso', 'latte', 'barista', 'bakery', 'warm cup'],
  },
  {
    id: 'study',
    terms: ['study', 'studying', 'focus', 'focused', 'concentration', 'concentrate', 'homework', 'reading', 'library', 'revision', 'exam', 'exams', 'coding', 'programming', 'work', 'working', 'office', 'productivity', 'deep work', 'desk', 'lofi', 'lo-fi', 'chillhop'],
  },
  {
    id: 'sleep',
    terms: ['sleep', 'sleeping', 'sleepy', 'bedtime', 'lullaby', 'insomnia', 'nap', 'rest', 'resting', 'dreams'],
  },
  {
    id: 'night',
    terms: ['night', 'nights', 'midnight', 'late night', 'late-night', 'tonight', 'evening', 'nocturnal', 'after dark', 'moon', 'moonlight', 'moonlit', 'starry', 'stars', 'city lights'],
  },
  {
    id: 'rain',
    terms: ['rain', 'rains', 'rainy', 'raining', 'rainfall', 'rainstorm', 'storm', 'stormy', 'thunder', 'thunderstorm', 'drizzle', 'wet', 'puddle', 'puddles', 'downpour'],
  },
  {
    id: 'city',
    terms: ['city', 'urban', 'street', 'streets', 'downtown', 'skyline', 'subway', 'metro', 'traffic', 'neon', 'city lights'],
  },
  {
    id: 'driving',
    terms: ['drive', 'driving', 'road', 'road trip', 'roadtrip', 'highway', 'cruise', 'cruising', 'commute', 'car', 'automobile', 'journey', 'travel', 'open road'],
  },
  {
    id: 'train',
    terms: ['train', 'trains', 'railway', 'railroad', 'station', 'platform', 'last train', 'departure'],
  },
  {
    id: 'summer',
    terms: ['summer', 'beach', 'beachy', 'ocean', 'sea', 'seaside', 'waves', 'tropical', 'vacation', 'holiday', 'sunshine', 'surf', 'surfing', 'island', 'pool', 'sand'],
  },
  {
    id: 'winter',
    terms: ['winter', 'snow', 'snowy', 'snowfall', 'cold', 'freezing', 'ice', 'icy', 'christmas', 'xmas', 'holiday', 'holiday season', 'festive', 'frost'],
  },
  {
    id: 'autumn',
    terms: ['autumn', 'fall', 'harvest', 'leaves', 'foliage', 'october', 'september'],
  },
  {
    id: 'spring',
    terms: ['spring', 'blossom', 'blossoms', 'bloom', 'blooming', 'flower', 'flowers', 'meadow'],
  },
  {
    id: 'sunset',
    terms: ['sunset', 'dusk', 'golden hour', 'twilight', 'evening glow'],
  },
  {
    id: 'space',
    terms: ['space', 'cosmic', 'cosmos', 'galaxy', 'galactic', 'universe', 'planet', 'planets', 'astronaut', 'rocket', 'interstellar', 'orbit', 'nebula'],
  },
  {
    id: 'nature',
    terms: ['forest', 'woods', 'woodland', 'nature', 'natural', 'tree', 'trees', 'meadow', 'river', 'stream', 'mountain', 'mountains', 'countryside', 'wilderness', 'hiking', 'hike', 'outdoors', 'camping', 'breeze'],
  },
  {
    id: 'party',
    terms: ['party', 'celebration', 'celebrate', 'festival', 'festive', 'disco', 'night out', 'birthday', 'dancefloor'],
  },
  {
    id: 'gaming',
    terms: ['game', 'gaming', 'gamer', 'video game', 'arcade', 'esports', 'cyberpunk', 'battle', 'quest', 'boss fight', '8-bit', 'chiptune', 'pixel'],
  },
  {
    id: 'wedding',
    terms: ['wedding', 'bride', 'groom', 'ceremony', 'vows', 'reception', 'first dance'],
  },
  {
    id: 'kids',
    terms: ['kids', 'kid', 'children', 'child', 'baby', 'babies', 'playground', 'nursery', 'lullaby'],
  },
  {
    id: 'travel',
    terms: ['travel', 'traveling', 'travelling', 'journey', 'adventure', 'wanderlust', 'vacation', 'holiday', 'road trip', 'explore'],
  },
];

interface CompiledConcept {
  id: string;
  termForms: ReadonlyArray<{ raw: string; tokens: readonly string[]; compact: string; isCjk: boolean }>;
}

const COMPILED_CONCEPTS: readonly CompiledConcept[] = SEMANTIC_CONCEPTS.map((concept) => ({
  id: concept.id,
  termForms: concept.terms.map((raw) => {
    const folded = fold(raw);
    const tokens = tokenize(raw);
    return { raw: folded, tokens, compact: tokens.join(''), isCjk: containsCjk(folded) };
  }),
}));

const CONCEPT_TERMS_BY_ID = new Map<string, readonly string[]>(
  SEMANTIC_CONCEPTS.map((concept) => [concept.id, concept.terms]),
);

/** Chinese query words that expand to the same controlled English vocabulary. */
const CJK_QUERY_EXPANSIONS: ReadonlyArray<{ triggers: readonly string[]; concepts: readonly string[] }> = [
  { triggers: ['雨夜'], concepts: ['rain', 'night', 'city'] },
  { triggers: ['雨', '下雨', '雨天'], concepts: ['rain'] },
  { triggers: ['夜晚城市'], concepts: ['city', 'night'] },
  { triggers: ['霓虹'], concepts: ['city', 'synthwave'] },
  { triggers: ['夜', '夜晚', '深夜', '晚上'], concepts: ['night'] },
  { triggers: ['晚安', '助眠', '睡眠', '摇篮曲'], concepts: ['sleep', 'chill'] },
  { triggers: ['清晨', '晨光', '早晨', '早上', '日出'], concepts: ['morning'] },
  { triggers: ['咖啡'], concepts: ['coffee'] },
  { triggers: ['学习', '自习', '工作', '专注', '阅读', '写作业'], concepts: ['study'] },
  { triggers: ['放松', '安静', '平静', '舒缓', '轻松', '治愈'], concepts: ['chill'] },
  { triggers: ['温柔'], concepts: ['chill', 'romantic'] },
  { triggers: ['温暖'], concepts: ['cozy'] },
  { triggers: ['开心', '快乐'], concepts: ['happy'] },
  { triggers: ['欢快', '轻快'], concepts: ['happy', 'energetic'] },
  { triggers: ['阳光明媚'], concepts: ['happy', 'morning'] },
  { triggers: ['励志'], concepts: ['hopeful'] },
  { triggers: ['悲伤', '伤感', '孤独', '忧郁', '心碎'], concepts: ['sad'] },
  { triggers: ['失恋'], concepts: ['sad', 'romantic'] },
  { triggers: ['浪漫', '爱情', '恋爱', '甜蜜'], concepts: ['romantic'] },
  { triggers: ['婚礼'], concepts: ['wedding', 'romantic'] },
  { triggers: ['梦幻'], concepts: ['dreamy'] },
  { triggers: ['怀旧', '经典'], concepts: ['nostalgic'] },
  { triggers: ['复古'], concepts: ['nostalgic', 'synthwave'] },
  { triggers: ['摇滚'], concepts: ['rock'] },
  { triggers: ['流行'], concepts: ['pop'] },
  { triggers: ['民谣'], concepts: ['folk'] },
  { triggers: ['爵士'], concepts: ['jazz'] },
  { triggers: ['电子', '电音'], concepts: ['electronic'] },
  { triggers: ['合成器'], concepts: ['synthwave', 'electronic'] },
  { triggers: ['蒸汽波'], concepts: ['synthwave'] },
  { triggers: ['氛围'], concepts: ['ambient'] },
  { triggers: ['嘻哈', '说唱'], concepts: ['hiphop'] },
  { triggers: ['灵魂'], concepts: ['soul'] },
  { triggers: ['蓝调', '布鲁斯'], concepts: ['blues'] },
  { triggers: ['乡村'], concepts: ['country'] },
  { triggers: ['古典'], concepts: ['classical'] },
  { triggers: ['交响', '管弦'], concepts: ['classical', 'cinematic'] },
  { triggers: ['电影', '影视', '史诗'], concepts: ['cinematic'] },
  { triggers: ['雷鬼'], concepts: ['reggae'] },
  { triggers: ['拉丁'], concepts: ['latin'] },
  { triggers: ['金属'], concepts: ['metal'] },
  { triggers: ['朋克'], concepts: ['punk'] },
  { triggers: ['古风', '国风', '中国风', '东方', '禅'], concepts: ['traditional'] },
  { triggers: ['日本'], concepts: ['japanese'] },
  { triggers: ['韩国'], concepts: ['korean'] },
  { triggers: ['印度'], concepts: ['indian'] },
  { triggers: ['凯尔特'], concepts: ['celtic'] },
  { triggers: ['钢琴'], concepts: ['piano'] },
  { triggers: ['吉他'], concepts: ['guitar'] },
  { triggers: ['弦乐', '小提琴', '大提琴'], concepts: ['strings'] },
  { triggers: ['鼓', '打击乐', '节奏', '节拍'], concepts: ['drums'] },
  { triggers: ['贝斯'], concepts: ['bass'] },
  { triggers: ['长笛', '笛子'], concepts: ['flute'] },
  { triggers: ['萨克斯', '小号'], concepts: ['sax'] },
  { triggers: ['管风琴'], concepts: ['organ'] },
  { triggers: ['轻音乐', '纯音乐', '无人声', '伴奏'], concepts: ['instrumental', 'chill'] },
  { triggers: ['女声'], concepts: ['femalevocal'] },
  { triggers: ['男声'], concepts: ['malevocal'] },
  { triggers: ['合唱', '和声'], concepts: ['choir'] },
  { triggers: ['耳语'], concepts: ['whisper'] },
  { triggers: ['夏天', '夏日', '海滩', '海边', '海洋', '阳光'], concepts: ['summer'] },
  { triggers: ['冬天', '雪', '圣诞'], concepts: ['winter'] },
  { triggers: ['秋天'], concepts: ['autumn'] },
  { triggers: ['春天'], concepts: ['spring'] },
  { triggers: ['日落', '黄昏'], concepts: ['sunset'] },
  { triggers: ['星空'], concepts: ['space', 'night'] },
  { triggers: ['宇宙', '太空'], concepts: ['space'] },
  { triggers: ['自然', '森林', '山', '河流', '露营'], concepts: ['nature'] },
  { triggers: ['派对', '舞会', '跳舞'], concepts: ['party', 'electronic'] },
  { triggers: ['游戏'], concepts: ['gaming'] },
  { triggers: ['赛博朋克'], concepts: ['gaming', 'synthwave'] },
  { triggers: ['战斗'], concepts: ['gaming', 'cinematic'] },
  { triggers: ['儿童', '孩子'], concepts: ['kids'] },
  { triggers: ['旅行', '旅途'], concepts: ['travel'] },
  { triggers: ['火车', '车站'], concepts: ['train'] },
  { triggers: ['公路', '开车'], concepts: ['driving'] },
  { triggers: ['城市', '街道'], concepts: ['city'] },
];

/** Language names/codes accepted in prompts. Canonical value is the catalog language code. */
const LANGUAGE_ALIASES: Readonly<Record<string, readonly string[]>> = {
  en: ['english', 'eng'],
  zh: ['chinese', 'mandarin', 'cantonese', '中文', '汉语', '国语', '粤语'],
  ja: ['japanese', '日本語'],
  ko: ['korean', '한국어'],
  es: ['spanish', 'espanol', 'español'],
  fr: ['french', 'francais', 'français'],
  de: ['german', 'deutsch'],
  pt: ['portuguese', 'portugues', 'português'],
  it: ['italian', 'italiano'],
  ru: ['russian'],
  ar: ['arabic'],
  hi: ['hindi'],
  th: ['thai'],
  vi: ['vietnamese'],
  tr: ['turkish'],
  nl: ['dutch'],
  pl: ['polish'],
  sv: ['swedish'],
};

const LANGUAGE_ALIAS_TO_CODE = new Map<string, string>();
for (const [code, aliases] of Object.entries(LANGUAGE_ALIASES)) {
  for (const alias of aliases) LANGUAGE_ALIAS_TO_CODE.set(fold(alias), code);
}

function canonicalLanguage(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const folded = fold(raw).trim();
  if (folded.length === 0) return null;
  const base = folded.split(/[-_\s]/)[0] ?? folded;
  if (base in LANGUAGE_ALIASES) return base;
  const aliased = LANGUAGE_ALIAS_TO_CODE.get(folded) ?? LANGUAGE_ALIAS_TO_CODE.get(base);
  return aliased ?? base;
}

function singularForms(token: string): string[] {
  const forms = new Set<string>([token]);
  if (token.length > 3 && token.endsWith('ies')) forms.add(`${token.slice(0, -3)}y`);
  if (token.length > 4 && token.endsWith('ing')) {
    forms.add(token.slice(0, -3));
    forms.add(`${token.slice(0, -3)}e`);
  }
  if (token.length > 3 && token.endsWith('ed')) {
    forms.add(token.slice(0, -2));
    forms.add(token.slice(0, -1));
  }
  if (token.length > 3 && token.endsWith('es')) forms.add(token.slice(0, -2));
  if (token.length > 3 && token.endsWith('s') && !token.endsWith('ss')) forms.add(token.slice(0, -1));
  return [...forms];
}

interface TriggerContext {
  foldedQuery: string;
  queryTokens: readonly string[];
  queryForms: ReadonlySet<string>;
  queryCompact: string;
}

function triggerMatchesConcept(
  concept: CompiledConcept,
  ctx: TriggerContext,
): boolean {
  for (const term of concept.termForms) {
    if (term.isCjk) {
      if (ctx.foldedQuery.includes(term.raw)) return true;
      continue;
    }
    if (term.tokens.length === 0) continue;
    if (term.tokens.length === 1) {
      for (const form of singularForms(term.tokens[0])) {
        if (ctx.queryForms.has(form)) return true;
      }
      continue;
    }
    if (containsTokenSequence(ctx.queryTokens, term.tokens)) return true;
    if (term.compact.length >= 4 && ctx.queryCompact.includes(term.compact)) return true;
  }
  return false;
}

function containsTokenSequence(haystack: readonly string[], needle: readonly string[]): boolean {
  if (needle.length === 0 || needle.length > haystack.length) return false;
  for (let i = 0; i <= haystack.length - needle.length; i += 1) {
    let matched = true;
    for (let j = 0; j < needle.length; j += 1) {
      if (haystack[i + j] !== needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

interface CompiledQueryTerm {
  raw: string;
  cjk: boolean;
  parts: readonly string[];
  forms: readonly string[];
  compact: string;
}

function compileQueryTerm(raw: string): CompiledQueryTerm {
  const folded = fold(raw);
  const parts = tokenize(folded);
  return {
    raw: folded,
    cjk: containsCjk(folded),
    parts,
    forms: parts.flatMap((part) => singularForms(part)),
    compact: parts.join(''),
  };
}

interface QueryProfile {
  directTerms: readonly CompiledQueryTerm[];
  expandedTerms: readonly CompiledQueryTerm[];
  instrumental: boolean;
  vocal: boolean;
  gender: 'female' | 'male' | null;
  targetLanguages: ReadonlySet<string>;
  hasSignal: boolean;
}

function addEnglishTerm(target: Set<string>, raw: string): void {
  const folded = fold(raw).trim();
  if (folded.length === 0 || STOPWORDS.has(folded)) return;
  target.add(folded);
}

function buildQueryProfile(query: string): QueryProfile {
  const foldedQuery = fold(query).trim();
  const queryTokens = tokenize(query);
  const queryForms = new Set<string>();
  for (const token of queryTokens) {
    for (const form of singularForms(token)) queryForms.add(form);
  }
  const ctx: TriggerContext = {
    foldedQuery,
    queryTokens,
    queryForms,
    queryCompact: queryTokens.join(''),
  };

  const directSet = new Set<string>();
  for (const term of extractMatchTerms(query)) {
    if (containsCjk(term)) {
      directSet.add(term);
    } else if (!STOPWORDS.has(term)) {
      directSet.add(fold(term));
    }
  }

  const expandedSet = new Set<string>();
  const triggered = new Set<string>();
  // "no vocals" / "without singing" request instrumental music, not vocals.
  const negatedVocals = /\b(?:no|without)\s+(?:vocals?|singing|lyrics)\b/.test(foldedQuery);
  for (const concept of COMPILED_CONCEPTS) {
    if (negatedVocals && concept.id === 'vocals') continue;
    if (!triggerMatchesConcept(concept, ctx)) continue;
    triggered.add(concept.id);
    for (const raw of CONCEPT_TERMS_BY_ID.get(concept.id) ?? []) {
      addEnglishTerm(expandedSet, raw);
    }
  }

  for (const expansion of CJK_QUERY_EXPANSIONS) {
    if (!expansion.triggers.some((trigger) => foldedQuery.includes(fold(trigger)))) continue;
    for (const conceptId of expansion.concepts) {
      triggered.add(conceptId);
      for (const raw of CONCEPT_TERMS_BY_ID.get(conceptId) ?? []) {
        addEnglishTerm(expandedSet, raw);
      }
    }
  }
  if (negatedVocals) {
    for (const term of ['vocal', 'vocals', 'voice', 'voices', 'singing', 'lyrics', 'ballad', 'singer']) {
      directSet.delete(term);
    }
  }

  // Query words in any language map onto the catalog's ISO language codes.
  const targetLanguages = new Set<string>();
  for (const token of queryTokens) {
    const code = LANGUAGE_ALIAS_TO_CODE.get(token);
    if (code) targetLanguages.add(code);
  }
  for (const [code, aliases] of Object.entries(LANGUAGE_ALIASES)) {
    if (aliases.some((alias) => containsCjk(alias) && foldedQuery.includes(fold(alias)))) {
      targetLanguages.add(code);
    }
  }
  // A bare two-letter ISO code in the prompt is accepted as a language signal.
  for (const token of queryTokens) {
    if (token.length === 2 && token in LANGUAGE_ALIASES) targetLanguages.add(token);
  }

  for (const term of directSet) expandedSet.delete(term);

  const gender: 'female' | 'male' | null = triggered.has('femalevocal')
    ? triggered.has('malevocal') ? null : 'female'
    : triggered.has('malevocal') ? 'male' : null;
  const instrumental = triggered.has('instrumental');
  const vocal = triggered.has('vocals') || gender !== null;
  return {
    directTerms: [...directSet].map(compileQueryTerm),
    expandedTerms: [...expandedSet].map(compileQueryTerm),
    instrumental,
    vocal,
    gender,
    targetLanguages,
    hasSignal:
      directSet.size > 0 ||
      expandedSet.size > 0 ||
      targetLanguages.size > 0 ||
      instrumental ||
      vocal,
  };
}

interface TrackFieldView {
  text: string;
  tokens: readonly string[];
  tokenSet: ReadonlySet<string>;
  compact: string;
}

interface TrackView {
  title: TrackFieldView;
  caption: TrackFieldView;
  tags: TrackFieldView;
  vocal: TrackFieldView;
  language: TrackFieldView;
  combinedText: string;
  allTokens: readonly string[];
  languageCode: string | null;
  hasVocal: boolean;
  vocalFolded: string;
}

function buildFieldView(raw: string): TrackFieldView {
  const text = fold(raw);
  const tokens = text.match(/[a-z0-9]+/g) ?? [];
  const tokenSet = new Set<string>();
  for (const token of tokens) {
    for (const form of singularForms(token)) tokenSet.add(form);
  }
  return { text, tokens, tokenSet, compact: tokens.join('') };
}

function buildTrackView(track: MatchableTrack): TrackView {
  const title = buildFieldView(track.title);
  const caption = buildFieldView(track.caption);
  const tags = buildFieldView(track.tags.join(' '));
  const vocal = buildFieldView(track.vocalStyle ?? '');
  const languageCode = canonicalLanguage(track.language);
  const languageAliases = languageCode ? LANGUAGE_ALIASES[languageCode] ?? [] : [];
  const languageRaw = [track.language, ...languageAliases].join(' ');
  const language = buildFieldView(languageRaw);
  const combinedText = [title.text, caption.text, tags.text, vocal.text, language.text].join(' ');
  const allTokens = [...title.tokens, ...caption.tokens, ...tags.tokens, ...vocal.tokens];
  const vocalFolded = vocal.text;
  const vocalMetadata = /\b(instrumental|no vocals?|without vocals?|no lyrics|voiceless|music only)\b/.test(
    vocalFolded,
  )
    ? ''
    : vocalFolded;
  const textualVocalCue = /\b(vocals?|singer|singing|sung|voice|voices|choir|rapping|rapper|humming|hums|chant|anthemic chorus)\b/.test(
    `${caption.text} ${tags.text}`,
  );
  const hasVocal = vocalMetadata.length > 0 || textualVocalCue;
  return { title, caption, tags, vocal, language, combinedText, allTokens, languageCode, hasVocal, vocalFolded };
}

function termMatchesField(term: CompiledQueryTerm, field: TrackFieldView, allowCompact: boolean): boolean {
  if (field.text.length === 0) return false;
  if (term.cjk) return field.text.includes(term.raw);
  if (term.parts.length === 0) return false;
  if (term.parts.length === 1) {
    const token = term.parts[0];
    for (const form of term.forms) {
      if (field.tokenSet.has(form)) return true;
    }
    if (field.tokenSet.has(`${token}s`) || field.tokenSet.has(`${token}es`)) return true;
    if (allowCompact && token.length >= 4 && field.compact.includes(token)) return true;
    return false;
  }
  if (containsTokenSequence(field.tokens, term.parts)) return true;
  if (allowCompact && term.compact.length >= 5 && field.compact.includes(term.compact)) return true;
  return false;
}

const DIRECT_FIELD_WEIGHTS = { title: 5, tags: 5, caption: 2, vocal: 3, language: 2 } as const;
const EXPANDED_FIELD_WEIGHTS = { title: 3, tags: 3, caption: 1.2, vocal: 2, language: 2 } as const;

function scoreTerm(
  view: TrackView,
  term: CompiledQueryTerm,
  weights: typeof DIRECT_FIELD_WEIGHTS | typeof EXPANDED_FIELD_WEIGHTS,
): number {
  let score = 0;
  const allowCompact = !term.cjk;
  if (termMatchesField(term, view.title, allowCompact)) score += weights.title;
  if (termMatchesField(term, view.tags, allowCompact)) score += weights.tags;
  if (termMatchesField(term, view.caption, allowCompact)) score += weights.caption;
  if (termMatchesField(term, view.vocal, allowCompact)) score += weights.vocal;
  if (termMatchesField(term, view.language, allowCompact)) score += weights.language;
  return score;
}

function scoreViewWithProfile(view: TrackView, profile: QueryProfile): number {
  let score = 0;
  for (const term of profile.directTerms) {
    score += scoreTerm(view, term, DIRECT_FIELD_WEIGHTS);
  }
  for (const term of profile.expandedTerms) {
    score += scoreTerm(view, term, EXPANDED_FIELD_WEIGHTS);
  }
  if (view.languageCode !== null && profile.targetLanguages.has(view.languageCode)) {
    score += 6;
  }
  if (profile.instrumental) {
    if (!view.hasVocal) score += 5;
  }
  if (profile.vocal && view.hasVocal) {
    score += 2;
  }
  if (profile.gender !== null) {
    const mentionsFemale = /\b(female|woman|women|girl|feminine|she)\b/.test(view.vocalFolded);
    const mentionsMale = /\b(male|man|men|boy|masculine|he)\b/.test(view.vocalFolded);
    if (profile.gender === 'female') {
      if (mentionsFemale) score += 5;
      else if (mentionsMale) score -= 4;
    } else {
      if (mentionsMale) score += 5;
      else if (mentionsFemale) score -= 4;
    }
  }
  return Math.max(0, score);
}

/**
 * Legacy-compatible helper: score one track against already-extracted terms
 * using field-aware weighting over title/caption/tags/vocal_style/language.
 */
export function scoreTrackForQuery(track: MatchableTrack, terms: readonly string[]): number {
  if (terms.length === 0) return 0;
  const view = buildTrackView(track);
  let score = 0;
  for (const term of terms) {
    score += scoreTerm(view, compileQueryTerm(term), DIRECT_FIELD_WEIGHTS);
  }
  return score;
}

function compareRanked<T extends MatchableTrack>(a: RankedMatch<T>, b: RankedMatch<T>): number {
  return b.score - a.score || compareTrackRotation(a.track, b.track);
}

/**
 * Semantic ranking over title/caption/tags/vocal_style/language with
 * controlled-vocabulary query expansion and synonym matching.
 */
export function rankLibraryMatches<T extends MatchableTrack>(
  tracks: readonly T[],
  query: string,
): Array<RankedMatch<T>> {
  const profile = buildQueryProfile(query);
  if (!profile.hasSignal) return [];
  const ranked: Array<RankedMatch<T>> = [];
  for (const track of tracks) {
    const score = scoreViewWithProfile(buildTrackView(track), profile);
    if (score > 0) ranked.push({ track, score });
  }
  return ranked.sort(compareRanked);
}

/**
 * Up to `limit` closest available tracks for a prompt that had no acceptable
 * match. Semantic closeness is preferred, then token-prefix closeness, then
 * deterministic rotation order (never random). Tracks in `excludeIds` are only
 * used to fill remaining slots so requests do not point at the current track.
 */
export function selectSimilarTracks<T extends MatchableTrack>(
  tracks: readonly T[],
  query: string,
  options: SimilarTrackOptions = {},
): T[] {
  const limit = Math.max(0, Math.trunc(options.limit ?? 3));
  if (limit === 0 || tracks.length === 0) return [];
  const exclude = new Set(options.excludeIds ?? []);
  const profile = buildQueryProfile(query);
  const queryTokens = tokenize(query).filter(
    (token) => token.length >= 3 && !STOPWORDS.has(token) && !containsCjk(token),
  );
  const entries = tracks.map((track) => {
    const view = buildTrackView(track);
    let score = scoreViewWithProfile(view, profile) * 10;
    if (score === 0 && queryTokens.length > 0) {
      let partial = 0;
      for (const queryToken of queryTokens) {
        const qForms = singularForms(queryToken);
        for (const trackToken of view.allTokens) {
          if (trackToken.length < 3 || STOPWORDS.has(trackToken)) continue;
          if (singularForms(trackToken).some((form) => qForms.includes(form))) {
            partial += 0.3;
            break;
          }
          if (
            queryToken.length >= 4 &&
            trackToken.length >= 4 &&
            (queryToken.startsWith(trackToken) || trackToken.startsWith(queryToken))
          ) {
            partial += 0.1;
            break;
          }
        }
      }
      score = partial;
    }
    return { track, score, excluded: exclude.has(track.id) };
  });
  entries.sort((a, b) => b.score - a.score || compareTrackRotation(a.track, b.track));
  const preferred = entries.filter((entry) => !entry.excluded);
  const rest = entries.filter((entry) => entry.excluded);
  return [...preferred, ...rest].slice(0, limit).map((entry) => entry.track);
}

/** Least recently played first (never-played tracks win), then lowest play count. */
export function pickLeastRecentlyPlayed<T extends MatchableTrack>(tracks: readonly T[]): T | null {
  if (tracks.length === 0) return null;
  return [...tracks].sort(compareTrackRotation)[0] ?? null;
}
