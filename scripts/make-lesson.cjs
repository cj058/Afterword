// Offline content production. Only generated WAVs, not eSpeak binaries, ship in the app.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const output = path.join(root, 'mobile/assets/lesson');
fs.mkdirSync(output, { recursive: true });
const executable = process.env.ESPEAK_PATH || path.join(root, '.tools/espeak-portable/eSpeak NG/espeak-ng.exe');
const lines = [
  ['The lights came on, but I stayed in my seat.', '灯亮了，我还坐在座位上。'],
  ['The little theater was almost empty.', '小剧院里几乎没人了。'],
  ['A woman near the door was putting on her coat.', '门边的一位女士正在穿外套。'],
  ['I had come to the show after a long day at work.', '忙碌了一天后，我来看这场演出。'],
  ["At first, I was too tired to think about anything.", '起初，我累得什么也不想。'],
  ['Then a young man on the stage began to sing.', '后来，台上一位年轻人唱起了歌。'],
  ['His song was about leaving home and finding a new place.', '他唱的是离开家、寻找新生活的故事。'],
  ["I didn't expect the music to stay with me.", '我没想到，散场后那段旋律还留在我脑海里。'],
  ['On the way home, I could still hear the last song.', '回家的路上，我仿佛还能听见最后那首歌。'],
  ['I walked slowly past the shops and the bus stop.', '我慢慢走过商店和公交站。'],
  ['For once, I did not look at my phone.', '这一次，我没有看手机。'],
  ['Some evenings give us a little more than we ask for.', '有些夜晚，带来的美好比期待的多一点。'],
];
function wavData(file) {
  const bytes = fs.readFileSync(file);
  if (bytes.toString('ascii', 0, 4) !== 'RIFF') throw Error('Invalid WAV');
  let fmt, data;
  for (let pos = 12; pos + 8 <= bytes.length;) {
    const name = bytes.toString('ascii', pos, pos + 4), len = bytes.readUInt32LE(pos + 4);
    if (name === 'fmt ') fmt = bytes.subarray(pos + 8, pos + 8 + len);
    if (name === 'data') data = bytes.subarray(pos + 8, pos + 8 + len);
    pos += 8 + len + (len % 2);
  }
  if (!fmt || !data || fmt.readUInt16LE(0) !== 1) throw Error('PCM required');
  return { fmt, data, rate: fmt.readUInt32LE(8) };
}
function synth(text, file) {
  execFileSync(executable, [`--path=${path.dirname(executable)}`, '-v', 'en-us', '-s', '135', '-w', file, text]);
  return wavData(file);
}
const chunks = []; let bytes = 0, format, rate;
const sentences = lines.map(([en, zh], i) => {
  const file = path.join(output, `s${String(i + 1).padStart(2, '0')}.wav`);
  const wav = synth(en, file); format ??= wav.fmt; rate ??= wav.rate;
  if (!format.equals(wav.fmt)) throw Error('Inconsistent format');
  const start = Math.round(bytes / rate * 1000);
  chunks.push(wav.data); bytes += wav.data.length;
  return { id: `s${i + 1}`, en, zh, start, end: Math.round(bytes / rate * 1000) };
});
const header = Buffer.alloc(44);
header.write('RIFF'); header.writeUInt32LE(36 + bytes, 4); header.write('WAVEfmt ', 8);
header.writeUInt32LE(16, 16); format.copy(header, 20, 0, 16);
header.write('data', 36); header.writeUInt32LE(bytes, 40);
fs.writeFileSync(path.join(output, 'after-the-show.wav'), Buffer.concat([header, ...chunks]));
for (let i = 1; i <= lines.length; i++) fs.unlinkSync(path.join(output, `s${String(i).padStart(2, '0')}.wav`));
for (const word of ['expect', 'seat', 'song']) synth(word, path.join(output, `${word}.wav`));
const crypto = require('node:crypto');
const audioSha256 = crypto.createHash('sha256').update(fs.readFileSync(path.join(output, 'after-the-show.wav'))).digest('hex');
fs.writeFileSync(path.join(output, 'lesson.json'), JSON.stringify({ id: 'after-the-show', version: 1,
  title: 'After the Show', translation: '散场之后', level: 'A2', topics: ['剧院', '音乐', '下班之后'],
  audio: 'assets/lesson/after-the-show.wav', durationMs: sentences.at(-1).end, audioSha256,
  source: 'Afterword original text and translations; eSpeak NG 1.52.0 en-us formant synthesis',
  license: 'CC0-1.0 (original text, translations and generated formant audio); eSpeak tool GPL-3.0-or-later, not distributed',
  sentences }, null, 2));
console.log(`Generated ${sentences.length} sentences, ${sentences.at(-1).end} ms, sha256 ${audioSha256}`);
