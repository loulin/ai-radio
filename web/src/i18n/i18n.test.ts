import { describe, expect, it } from 'vitest';
import { LOCALES, LOCALE_META, MESSAGES, isLocale, matchLocale, translateMessage } from './index';
import { zhCN } from './zh-CN';
import type { MessageKey } from './zh-CN';

function placeholders(text: string): string[] {
  return [...text.matchAll(/\{(\w+)\}/g)].map((match) => match[1]).sort();
}

describe('Midnight FM message catalogs', () => {
  const sourceKeys = Object.keys(zhCN) as MessageKey[];

  it('ships exactly the ten supported interface locales', () => {
    expect(LOCALES).toHaveLength(10);
    expect(new Set(LOCALES).size).toBe(LOCALES.length);
    expect(LOCALE_META.ar.dir).toBe('rtl');
    expect(LOCALES.filter((locale) => LOCALE_META[locale].dir === 'rtl')).toEqual(['ar']);
  });

  it('has every source key and placeholder in every locale', () => {
    for (const locale of LOCALES) {
      const table = MESSAGES[locale];
      expect(Object.keys(table)).toHaveLength(sourceKeys.length);
      for (const key of sourceKeys) {
        expect(table[key], locale + ' / ' + key).toBeTruthy();
        expect(placeholders(table[key]), locale + ' / ' + key).toEqual(placeholders(zhCN[key]));
      }
    }
  });

  it('interpolates named values and keeps unknown placeholders intact', () => {
    expect(translateMessage('en', '曲库里有 {count} 首可回望的歌。慢慢翻，不必急着找。', { count: 12 })).toContain('12');
    expect(translateMessage('en', '约 {time}', { time: '2:30' })).toContain('2:30');
    expect(translateMessage('en', '约 {time}')).toContain('{time}');
  });

  it('matches regional browser language tags to supported locales', () => {
    expect(matchLocale('en-GB')).toBe('en');
    expect(matchLocale('pt-BR')).toBe('pt');
    expect(matchLocale('es-419')).toBe('es');
    expect(matchLocale('zh-Hant')).toBe('zh-CN');
    expect(matchLocale('fr_CA')).toBe('fr');
    expect(matchLocale('nl-NL')).toBeNull();
    expect(isLocale('ar')).toBe(true);
    expect(isLocale('xx')).toBe(false);
  });
});
