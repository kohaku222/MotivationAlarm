"""アラーム音を数式から合成する（録音を使わないので、権利の心配がない）。

メロディは作曲者の死後70年以上たった曲（パブリックドメイン）だけを使う。
AlarmKit で確実に鳴らすため、どれも30秒未満・繰り返して鳴らす前提で作る。

使い方:
    uv run --with numpy --with mido python scripts/sounds/make_alarm_sounds.py <出力フォルダ>
出力: <名前>.caf（WAV を作って macOS の afconvert で変換。44.1kHz・16bit・ステレオ。今の alarm.caf と同じ形式）
"""

import subprocess
import sys
import wave
from pathlib import Path

import numpy as np

RATE = 44100
SOURCES = Path(__file__).parent / "sources"


# MARK: - 音の部品

def freq(note: str) -> float:
    """'A4' 'C#5' 'Eb3' などを周波数に。休符は 'R'"""
    names = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}
    pitch = names[note[0]]
    rest = note[1:]
    if rest.startswith("#"):
        pitch += 1
        rest = rest[1:]
    elif rest.startswith("b"):
        pitch -= 1
        rest = rest[1:]
    octave = int(rest)
    return 440.0 * 2 ** ((pitch + (octave - 4) * 12) / 12)


def tone(f: float, seconds: float, partials, decay: float, attack: float = 0.005) -> np.ndarray:
    """倍音を重ねて、立ち上がり→減衰する1音。partials は (倍率, 強さ) の並び"""
    t = np.arange(int(RATE * seconds)) / RATE
    wave_ = sum(a * np.sin(2 * np.pi * f * m * t) for m, a in partials)
    env = np.minimum(t / attack, 1.0) * np.exp(-t / decay)
    # 末尾をなめらかに切る（プツッという音を防ぐ）
    fade = min(len(t), int(RATE * 0.01))
    env[-fade:] *= np.linspace(1, 0, fade)
    return wave_ * env


MARIMBA = [(1, 1.0), (4, 0.25), (10, 0.05)]
MUSIC_BOX = [(1, 1.0), (2, 0.35), (3, 0.15), (5.4, 0.08)]
CHIME = [(1, 1.0), (2.76, 0.4), (5.4, 0.2), (8.93, 0.08)]
BELL = [(1, 1.0), (2, 0.6), (3, 0.4), (4.2, 0.3), (5.4, 0.2)]


def melody(notes, beat: float, partials, decay: float, ring: float = 1.6) -> np.ndarray:
    """(音名, 拍数) の並びを1本の音にする。各音は次の音に重なって響き終わる"""
    total = sum(b for _, b in notes) * beat + ring
    out = np.zeros(int(RATE * total))
    pos = 0.0
    for name, beats in notes:
        if name != "R":
            note = tone(freq(name), beats * beat + ring, partials, decay)
            start = int(RATE * pos)
            out[start:start + len(note)] += note[: len(out) - start]
        pos += beats * beat
    return out


def normalize(x: np.ndarray, peak_db: float = -1.0) -> np.ndarray:
    return x / np.max(np.abs(x)) * 10 ** (peak_db / 20)


def save(x: np.ndarray, name: str, out_dir: Path) -> None:
    x = normalize(x)
    assert len(x) / RATE < 30, f"{name} は30秒未満にする（{len(x) / RATE:.1f}秒）"
    pcm = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    stereo = np.column_stack([pcm, pcm]).ravel()
    wav = out_dir / f"{name}.wav"
    with wave.open(str(wav), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(stereo.tobytes())
    caf = out_dir / f"{name}.caf"
    subprocess.run(["afconvert", "-f", "caff", "-d", "LEI16", str(wav), str(caf)], check=True)
    wav.unlink()  # 途中の WAV は残さない
    print(f"✅ {name}: {len(x) / RATE:.1f}秒 → {caf}")


# MARK: - 5種類（1つ目は今の alarm.caf なので作らない）

def morning() -> np.ndarray:
    """グリーグ「朝」（ペール・ギュント第1組曲、1875年。グリーグは1907年没）の冒頭4小節をマリンバで。
    音は Wikimedia Commons のパブリックドメインの主題譜（Orchesterwerke Romantik Themen.pdf の287ページ）から写した。
    6/8拍子・ホ長調。小さな装飾音は省く"""
    e, s = 1, 0.5  # 8分音符、16分音符
    phrase = [
        ("B5", e), ("G#5", e), ("F#5", e), ("E5", e), ("F#5", e), ("G#5", e),
        ("B5", e), ("G#5", e), ("F#5", e), ("E5", e), ("F#5", s), ("G#5", s), ("F#5", s), ("G#5", s),
        ("B5", e), ("G#5", e), ("B5", e), ("C#6", e), ("G#5", e), ("C#6", e),
        ("B5", e), ("G#5", e), ("F#5", e), ("E5", 2 * e), ("R", e),
    ]
    beat = 0.3
    first = melody(phrase, beat, MARIMBA, decay=0.45)
    # 2回目は1オクターブ下を重ねて厚くし、目覚ましとして強めにする
    low = [(n[:-1] + str(int(n[-1]) - 1) if n != "R" else n, b) for n, b in phrase]
    second = melody(phrase, beat, MARIMBA, decay=0.45) + 0.6 * melody(low, beat, MARIMBA, decay=0.5)
    return np.concatenate([first * 0.75, second])


def turkish_march() -> np.ndarray:
    """モーツァルト「トルコ行進曲」（ピアノ・ソナタ第11番 K.331 第3楽章、1783年頃）の冒頭8小節を、両手ともオルゴール風に。
    音とリズムは Mutopia Project のパブリックドメインの楽譜データ（sources/KV331_3_RondoAllaTurca.mid、
    https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=108 ）からそのまま読む"""
    import mido  # このときだけ使う

    midi = mido.MidiFile(SOURCES / "KV331_3_RondoAllaTurca.mid")
    quarter = 0.42  # 4分音符の長さ（秒）
    end_beat = 16  # 8小節（2/4拍子）
    out = np.zeros(int(RATE * (end_beat * quarter + 1.2)))
    for track, volume in zip(midi.tracks[1:], [1.0, 0.45]):  # 右手、左手（伴奏は控えめ）
        tick = 0
        for msg in track:
            tick += msg.time
            beat = tick / midi.ticks_per_beat
            if msg.type != "note_on" or msg.velocity == 0 or beat >= end_beat:
                continue
            f = 440.0 * 2 ** ((msg.note - 69) / 12)
            note = volume * tone(f, 1.2, MUSIC_BOX, decay=0.3)
            start = int(RATE * beat * quarter)
            out[start:start + len(note)] += note[: len(out) - start]
    return np.concatenate([out * 0.8, out])


def gentle_chime() -> np.ndarray:
    """やさしいチャイム。最初の10秒でだんだん大きくなり、そのあとは大きいまま"""
    pattern = [("E5", 1), ("G#5", 1), ("B5", 1), ("E6", 2), ("B5", 1), ("G#5", 2)]
    once = melody(pattern, 0.32, CHIME, decay=0.9, ring=2.0)
    unit = len(once) - int(RATE * 2.0) + int(RATE * 0.3)
    total = int(RATE * 24)
    out = np.zeros(total + len(once))
    for start in range(0, total, unit):
        out[start:start + len(once)] += once
    out = out[:total]
    t = np.arange(total) / RATE
    ramp = np.clip(0.12 + 0.88 * (t / 10.0) ** 1.5, 0, 1)
    return out * ramp


def strong_bell() -> np.ndarray:
    """強いベル。昔の目覚まし時計のように、高い音を速く連打して短く休む"""
    hit = tone(1760, 0.09, BELL, decay=0.06, attack=0.001) + 0.5 * tone(2349, 0.09, BELL, decay=0.05, attack=0.001)
    burst = np.zeros(int(RATE * 1.4))
    for i in range(14):  # 0.07秒ごとに14回
        start = int(RATE * 0.07 * i)
        burst[start:start + len(hit)] += hit[: len(burst) - start]
    gap = np.zeros(int(RATE * 0.35))
    return np.concatenate([burst, gap] * 12)


def main() -> None:
    out_dir = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out_dir.mkdir(parents=True, exist_ok=True)
    save(morning(), "alarm_morning", out_dir)
    save(turkish_march(), "alarm_turkish", out_dir)
    save(gentle_chime(), "alarm_chime", out_dir)
    save(strong_bell(), "alarm_bell", out_dir)


if __name__ == "__main__":
    main()
