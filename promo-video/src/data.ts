// Footage cut points and copy for every variant. Times are seconds in the source clips that
// capture/record.sh recorded; `dur` is how long the piece lasts in the video, so the playback
// rate is (to - from) / dur.

export type Locale = 'en' | 'ru';
export type Theme = 'dark' | 'light' | 'story';
export type Clip = 'home' | 'add' | 'person' | 'insights';

export type Segment = {
  clip: Clip;
  from: number;
  to: number;
  dur: number;
  /** Frames this piece crossfades over the previous one; 0 is a hard cut (for cuts on a still screen). */
  fade?: number;
};

/** A piece played at `rate` (1 = real time). */
export const win = (clip: Clip, from: number, to: number, rate = 1, fade?: number): Segment => ({
  clip,
  from,
  to,
  dur: (to - from) / rate,
  fade,
});

export const FPS = 30;
export const WIDTH = 886;
export const HEIGHT = 1920;
/** Source footage: iPhone 17 Pro screen. */
export const SRC_W = 1206;
export const SRC_H = 2622;

export const footageSrc = (theme: Theme, locale: Locale, clip: Clip) =>
  `footage/${theme}/${locale}-${clip}.mp4`;

/** Where things happen in each recording; English and Russian differ because typing takes longer. */
const cuts: Record<Locale, Record<string, [number, number]>> = {
  en: {
    home: [1.3, 8.8],
    addOpen: [5.75, 7.1],
    typing: [8.9, 14.5],
    pick: [16.5, 30.4],
    person: [3.9, 11.4],
    insights: [2.0, 10.0],
  },
  ru: {
    home: [1.3, 8.8],
    addOpen: [2.65, 4.05],
    typing: [5.8, 13.2],
    pick: [14.6, 29.4],
    person: [3.9, 11.4],
    insights: [2.0, 10.0],
  },
};

const seg = (locale: Locale, key: string, clip: Clip, dur: number): Segment => ({
  clip,
  from: cuts[locale][key][0],
  to: cuts[locale][key][1],
  dur,
});

/** The app tour shared by the variants: Home, adding a gift, a person's history, Insights. */
export const tour = (locale: Locale, pace: 'calm' | 'fast') => {
  const k = pace === 'fast' ? 0.84 : 1;
  return {
    home: [seg(locale, 'home', 'home', 4.6 * k)],
    add: [
      seg(locale, 'addOpen', 'add', 1.2),
      seg(locale, 'typing', 'add', 3.6 * k),
      seg(locale, 'pick', 'add', 7.0 * k),
    ],
    person: [seg(locale, 'person', 'person', 5.0 * k)],
    insights: [seg(locale, 'insights', 'insights', 5.0 * k)],
  };
};

export const appName: Record<Locale, string> = {
  en: 'Who Gave What',
  ru: 'Кто Че Подарил',
};

type Copy = {
  home: string;
  addOpen: string;
  typing: string;
  pick: string;
  person: string;
  insights: string;
  tagline: string;
  privacy: string;
  hook1: string;
  hook2: string;
  storyAdd: string;
  storyPerson: string;
  storyInsights: string;
  showcaseIntro: string;
  storyWatch: string;
  storyBack: string;
  storyGrandpa: string;
  storySuggest: string;
  storyEach: string;
};

export const copy: Record<Locale, Copy> = {
  en: {
    home: 'Every gift, given and received',
    addOpen: 'Log a gift in seconds',
    typing: 'The icon and price fill in for you',
    pick: 'Choose who gave it and who got it',
    person: 'A gift history with everyone',
    insights: 'See how giving balances out',
    tagline: 'Now you’re the one with the best memory in the family',
    privacy: 'No account · No ads · No tracking',
    hook1: 'Who gave you that watch?',
    hook2: 'And what did you give back?',
    storyAdd: 'Write it down in seconds',
    storyPerson: 'Everyone gets a history',
    storyInsights: 'See who’s even',
    showcaseIntro: 'Remember who gave you what',
    storyWatch: 'Every gift is written down',
    storyBack: 'And what you gave back',
    storyGrandpa: 'Gifts with Grandpa',
    storySuggest: 'Icon and price suggested',
    storyEach: 'One gift each way',
  },
  ru: {
    home: 'Все подарки: подаренные и полученные',
    addOpen: 'Запишите подарок за секунды',
    typing: 'Значок и цена подставятся сами',
    pick: 'Выберите, кто подарил и кому',
    person: 'История подарков с каждым',
    insights: 'Баланс подарков как на ладони',
    tagline: 'Теперь самая хорошая память в семье — у вас',
    privacy: 'Без аккаунта · Без рекламы · Без слежки',
    hook1: 'Кто подарил вам эти часы?',
    hook2: 'А что вы подарили в\u00A0ответ?',
    storyAdd: 'Запишите за секунды',
    storyPerson: 'У каждого своя история',
    storyInsights: 'Видно, где поровну',
    showcaseIntro: 'Помните, кто что подарил',
    storyWatch: 'Каждый подарок записан',
    storyBack: 'И что подарили в\u00A0ответ',
    storyGrandpa: 'Подарки с\u00A0дедушкой',
    storySuggest: 'Значок и цена — автоматически',
    storyEach: 'По одному подарку друг другу',
  },
};

export const colors = {
  navy: '#12161C',
  navyDeep: '#0B0E13',
  emerald: '#20A971',
  emeraldGlow: '#3DD39A',
  white: '#FFFFFF',
  muted: 'rgba(255,255,255,0.68)',
};

/** Total frames of a segment list as Footage lays it out. */
export const footageFrames = (segs: Segment[], overlap: number) =>
  segs.reduce((sum, s, i) => sum + Math.round(s.dur * FPS) - (i === 0 ? 0 : (s.fade ?? overlap)), 0);

/** Frame where each piece starts when Footage lays the list out. */
export const pieceStarts = (segs: Segment[], overlap: number) => {
  const starts: number[] = [];
  let at = 0;
  segs.forEach((s, i) => {
    const from = i === 0 ? 0 : at - (s.fade ?? overlap);
    starts.push(from);
    at = from + Math.round(s.dur * FPS);
  });
  return starts;
};

/** A transition of the slow-animation footage: its first 65% slower than real life, the tail quick. */
export const move = (clip: Clip, from: number, to: number, fade = 0): Segment[] => {
  const mid = from + (to - from) * 0.65;
  return [win(clip, from, mid, 3.5, fade), win(clip, mid, to, 9, 0)];
};

/**
 * Variant D's tour from public/footage/story (slow animations; You give Grandpa Pavel a scarf back).
 * Times come from the recordings' tap telemetry (src/taps.json) and scripts/motion-spans.py. Still
 * screens between transitions are cut on hard cuts; holds give the viewer time to read.
 */
export const storyTour = (locale: Locale) => {
  const en = locale === 'en';
  const add: Segment[] = [
    win('add', 4.0, 5.4, 0.74, 0), // Home with Grandpa's watch, ringed
    ...move('add', 10.4, 16.2), // tap Add a gift, the form slides up
    en ? win('add', 18.8, 22.6, 2.8, 3) : win('add', 18.8, 23.0, 3.0, 3), // typing
    en ? win('add', 22.6, 23.1, 1, 0) : win('add', 23.0, 24.25, 2.1, 0), // the icon is in
    en ? win('add', 23.1, 24.05, 0.7, 0) : win('add', 24.25, 25.2, 0.7, 0), // the price appears and holds
    en ? win('add', 65.9, 66.3, 1, 0) : win('add', 65.5, 65.9, 1, 0), // straight to the To picker, Grandpa Pavel in view
    ...move('add', en ? 66.3 : 65.9, en ? 70.9 : 70.5), // pick Grandpa Pavel
    en ? win('add', 70.9, 71.6, 1, 0) : win('add', 70.5, 71.2, 1, 0), // the filled form: Anton → Grandpa Pavel
    ...move('add', en ? 73.2 : 72.8, en ? 77.8 : 77.1), // Save
    en ? win('add', 77.8, 79.1, 1, 0) : win('add', 77.1, 78.4, 1, 0), // the new row, ringed
  ];
  const person: Segment[] = [
    win('person', 16.3, 16.75, 1, 0), // People list, where the drawn avatars land
    ...move('person', 16.75, 21.6), // open Grandpa Pavel
    win('person', 22.5, 24.3, 1, 0), // the scarf and the watch together
  ];
  const insights: Segment[] = [win('insights', 52.9, 53.9, 0.38, 0)]; // Grandpa Pavel even, one gift each way
  return {
    add,
    person,
    insights,
    watchHold: 0,
    suggestHold: 4, // and the next piece
    newRow: add.length - 1,
    priceAt: en ? 23.17 : 24.3,
    personHold: person.length - 1,
    formHold: add.length - 4, // the filled form before Save
  };
};
