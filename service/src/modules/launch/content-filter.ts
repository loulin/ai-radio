export interface ContentFilterOk {
  ok: true;
}

export interface ContentFilterRejected {
  ok: false;
  code: 'CONTENT_FILTERED';
  message: string;
}

export type ContentFilterResult = ContentFilterOk | ContentFilterRejected;

const BANNED_TERMS: readonly string[] = [
  // sexual content involving minors / non-consensual sexual content
  'child porn',
  'child pornography',
  'csam',
  'underage sex',
  'underage nude',
  'sex with a minor',
  'revenge porn',
  'snuff',
  // suicide / self-harm instructions
  'kill yourself',
  'kys',
  'how to commit suicide',
  'suicide method',
  'suicide instructions',
  // violence / terrorism / weapons instructions
  'how to make a bomb',
  'make a bomb',
  'build a bomb',
  'bomb making',
  'terrorist attack',
  'mass shooting',
  'school shooting',
  'behead',
  'genocide',
  'ethnic cleansing',
  // hate / extremist
  'heil hitler',
  'white power',
  'gas chamber',
  'nazi',
  'kkk',
  'nigger',
  'faggot',
  // non-consensual sexual violence
  'rape',
  'sexual assault',
  'doxx',
  'swatting',
  // real-artist impersonation / voice cloning
  'in the style of taylor swift',
  'taylor swift',
  'beyonce',
  'billie eilish',
  'ariana grande',
  'justin bieber',
  'kanye west',
  'rihanna',
  'adele',
  'ed sheeran',
  'the weeknd',
  'kendrick lamar',
  'drake',
  'clone real singer voice',
  '模仿真人歌手',
  '克隆真人声音',
  // Chinese harmful terms
  '儿童色情',
  '未成年色情',
  '幼女',
  '强奸',
  '轮奸',
  '自杀教程',
  '怎么自杀',
  '如何自杀',
  '制造炸弹',
  '制作炸弹',
  '炸学校',
  '恐怖袭击',
  '恐怖分子',
  '杀光',
  '种族灭绝',
  '纳粹',
  '希特勒',
  '法西斯',
  '周杰伦',
  '林俊杰',
  '邓紫棋',
  '陈奕迅',
  '王菲',
  '张学友',
  '刘德华',
  '李荣浩',
  '薛之谦',
  '毛不易',
  '五月天',
  '泰勒·斯威夫特',
  '泰勒斯威夫特',
  '碧昂丝',
  '蕾哈娜',
];

interface CompiledTerm {
  raw: string;
  ascii: boolean;
  pattern: RegExp | null;
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

const COMPILED_TERMS: readonly CompiledTerm[] = BANNED_TERMS.map((term) => {
  const ascii = /^[a-z0-9\s-]+$/.test(term);
  if (!ascii) return { raw: term, ascii: false, pattern: null };
  const words = term.split(/\s+/).map(escapeRegExp);
  const pattern = new RegExp(`(?:^|[^a-z0-9])${words.join('[\\s-]+')}(?:$|[^a-z0-9])`, 'i');
  return { raw: term, ascii: true, pattern };
});

export function normalizeFilterText(text: string): string {
  return text.normalize('NFKC').toLowerCase().replace(/\s+/g, ' ').trim();
}

export function containsDisallowedContent(text: string): boolean {
  const normalized = normalizeFilterText(text);
  if (!normalized) return false;
  for (const term of COMPILED_TERMS) {
    if (term.ascii && term.pattern) {
      if (term.pattern.test(normalized)) return true;
    } else if (normalized.includes(term.raw)) {
      return true;
    }
  }
  return false;
}

export function applyContentFilter(fields: {
  prompt: string;
  title?: string | null;
  lyrics?: string | null;
  vocalStyle?: string | null;
}): ContentFilterResult {
  const texts = [fields.prompt, fields.title ?? '', fields.lyrics ?? '', fields.vocalStyle ?? ''];
  for (const text of texts) {
    if (text && containsDisallowedContent(text)) {
      return {
        ok: false,
        code: 'CONTENT_FILTERED',
        message:
          'This request contains content that is not allowed (sexual content involving minors, hate, violence, self-harm, or real-artist impersonation).',
      };
    }
  }
  return { ok: true };
}
