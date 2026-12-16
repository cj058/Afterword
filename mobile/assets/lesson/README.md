# After the Show

英文短文与简中译文为本项目原创。可使用 `node scripts/make-lesson.cjs` 重建音频和时间戳。
音频由 eSpeak NG 1.52.0 的内置 en-us 共振峰音色离线合成，无采样第三方录音，无在线朗读请求。
工具来源：https://github.com/espeak-ng/espeak-ng/releases/tag/1.52.0 。工具适用 GPL-3.0-or-later，工具及其语音数据不包含在手机包中。
本目录原创文本、翻译及生成的合成音频以 CC0-1.0 提供。合成音色比较机械，后续可替换为获授权的真人或自然音色配音。

逐句独立合成后拼接 PCM，字幕边界由最终 PCM 字节数 / 字节率计算，非估计时长。句首包含合成器自身短停顿；真实发音起点的 200 ms 指标仍需听辨和真机测量。
