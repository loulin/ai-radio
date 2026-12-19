import { describe, expect, it } from 'vitest';
import { cleanLibraryCaption, humanizeVoiceLabel } from './libraryPresentation';

describe('humanizeVoiceLabel', () => {
  it('turns Latin vocal styles into calm English labels', () => {
    expect(humanizeVoiceLabel('soft female')).toBe('Soft female vocal');
    expect(humanizeVoiceLabel('warm vocal')).toBe('Warm vocal');
    expect(humanizeVoiceLabel('bright_male')).toBe('Bright male vocal');
  });

  it('maps the catalog’s Chinese vocal styles to English and never leaks CJK', () => {
    expect(humanizeVoiceLabel('轻快男声')).toBe('Bright male vocal');
    expect(humanizeVoiceLabel('温暖男声')).toBe('Warm male vocal');
    expect(humanizeVoiceLabel('清澈女声')).toBe('Clear female vocal');
    expect(humanizeVoiceLabel('慵懒女声')).toBe('Languid female vocal');
    expect(humanizeVoiceLabel('男声嘶吼合唱')).toBe('Raw male choir');
    const unknown = humanizeVoiceLabel('某种未知的唱法');
    expect(unknown === null || !/[\u3400-\u9fff]/.test(unknown)).toBe(true);
  });

  it('hides instrumental / empty values', () => {
    expect(humanizeVoiceLabel(null)).toBeNull();
    expect(humanizeVoiceLabel('')).toBeNull();
    expect(humanizeVoiceLabel('instrumental')).toBeNull();
    expect(humanizeVoiceLabel('纯音乐')).toBeNull();
  });
});

describe('cleanLibraryCaption', () => {
  it('leaves clean English captions from the catalog untouched', () => {
    const clean = 'Warm acoustic folk for a slow morning, with gentle guitar, soft piano, and a breeze through the window.';
    expect(cleanLibraryCaption(clean)).toBe(clean);
    expect(cleanLibraryCaption(null)).toBe('');
    expect(cleanLibraryCaption('   ')).toBe('');
  });

  it('strips generation artifacts such as timed arrangement tags and model tags', () => {
    expect(cleanLibraryCaption('Warm late-night piano（微光版 #10:31）')).toBe('Warm late-night piano');
    expect(cleanLibraryCaption('Slow indie folk（木质温暖编曲 #11:16）')).toBe('Slow indie folk');
    expect(cleanLibraryCaption('Dreamy synth pop (ace-music)')).toBe('Dreamy synth pop');
    expect(cleanLibraryCaption('Soft lo-fi (午夜现场感 #09:02) ace_music')).toBe('Soft lo-fi');
    expect(cleanLibraryCaption('Quiet guitar（空灵混响氛围 #10:34）')).toBe('Quiet guitar');
  });
});
