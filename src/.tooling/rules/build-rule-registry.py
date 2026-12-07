#!/usr/bin/env python3
"""build-rule-registry.py - rule file の section に安定 ID を振り、階層ごとの台帳を維持する (= LLM 不使用)。

用途: 発火記録 (= そのセッションでどのルールが効いたか / 違反したか) の宛先となる ID を作る。
      ルール本体 file は無変更 (= 見出しに ID を書くと常時 load 層の容量を食うため)、
      台帳が「file + 見出し」で紐付ける。 紐付けが切れたら --check が検出する。

台帳は**階層ごと**に置く (= 階層自己完結):
  親        -> rules/registry.jsonl
  project   -> projects/<P>/rules/registry.jsonl
  subproject-> projects/<P>/subprojects/<S>/rules/registry.jsonl
               (= subproject の下にさらに subprojects/<S> が続く時も同じ形で、 何段でも)

  Why: 1 本にまとめると gitignored な階層の path が tracked file へ漏れる。

ID の頭の文字は階層の深さで決まる (= 親 R- / project P- / 1 段目の subproject S- / 2 段目 S2- / 3 段目 S3- …)。
  Why: 1 つの session が読むのは 親 → project → subproject → … の 1 本の系列で、 その発火記録は
       起動した階層の journal 1 本に並ぶ。 どの階層も R- の 1 番から振っていた間は、 同じ番号が
       系列の中に 2 つ 3 つ在り、 記録からはどの台帳の番号かを決められなかった。
  頭の文字が階層と違う行 (= 文字を分ける前に振った番号) は、 番号はそのままで文字だけ直し、
  直した時刻をその階層の rules/hits-since.json の `lettered_since` に 1 度だけ書く
  (= それより前の記録のうち、 番号が系列の中に 2 つ以上在る物を、 集計が数から外すための印)。

走らせ方:
  python3 .tooling/rules/build-rule-registry.py           # 全階層の台帳を更新
  python3 .tooling/rules/build-rule-registry.py --check   # 検査のみ (= 未登録 / 消滅を報告、 exit 1)

section が消えても行は retired: true で残す (= 過去の発火記録が宛先を失わないため)。

節が同じ階層の別の file へ移った時は、 退役と採番をせず、 元の行の ID と生まれのまま file を書き換える。
組は見出しの文で決め、 消える行が 1 つで、 階層に今その見出しが 1 か所だけ在る時に限る。 決まらなければ
退役と採番にして、 見出しを 1 行で出す。
  Why: ID が変わると、 直す前と後の違反の数を比べられない。 どこにでも在る見出しは別の節と組になりうる。
"""
import datetime
import glob
import json
import os
import re
import subprocess
import sys
from collections.abc import Iterable
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, ".tooling", "lib"))
from md_fences import fence_states  # noqa: E402
from tier_paths import id_letter, tier_files, tier_prefix  # noqa: E402

# 走査対象 = 全階層の rule 層 (= 親 / project / subproject、 subproject は何段でも)。
# skill は SKILL.md と、 同じ folder に分けて置いた md (= 場面ごとに割った続きの file) の両方
SKILL_FILES = ".claude/skills/*/*.md"
TARGET_GLOBS = [
    "CLAUDE.md",
    "rules/always.md",
    "profile/profile.md",
    SKILL_FILES,
]
# 全階層の folder からの相対
TIER_TARGET_GLOBS = [
    "rules/always.md",
    SKILL_FILES,
]
SKIP_BASENAMES = {"_README.md", "_template.md"}
# `_` prefix の階層 (= 雛形 / system) は対象外
SKIP_PATH_PARTS = ("_template-project", "_template-subproject", "_archive")


def outside_skill(path: str) -> bool:
    """skills の下の folder の md のうち、 SKILL.md の無い folder (= skill でない物) に在るか。"""
    parts = Path(path).parts
    in_skill_folder = len(parts) >= 4 and parts[-4:-2] == (".claude", "skills")
    return in_skill_folder and not os.path.exists(os.path.join(os.path.dirname(path), "SKILL.md"))


def target_files():
    found = [p for pat in TARGET_GLOBS for p in sorted(glob.glob(os.path.join(ROOT, pat)))]
    found += [str(p) for pat in TIER_TARGET_GLOBS for p in tier_files(Path(ROOT), pat)]
    out = []
    for p in found:
        if os.path.basename(p) in SKIP_BASENAMES or outside_skill(p):
            continue
        rel = os.path.relpath(p, ROOT)
        if any(part in rel.split(os.sep) for part in SKIP_PATH_PARTS):
            continue
        out.append(rel)
    return out


def tier_of(rel):
    """その file が属する階層 root を返す (= 親は空文字)。"""
    return os.sep.join(tier_prefix(rel.split(os.sep)))


LETTERED_NAME = "hits-since.json"
LETTERED_KEY = "lettered_since"


def declare_lettered(registry):
    """頭の文字を直した時刻を、 台帳の隣に 1 度だけ書く (= 既に在る宣言と他の鍵はそのまま)。"""
    path = os.path.join(os.path.dirname(registry), LETTERED_NAME)
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = {}
    if not isinstance(data, dict) or LETTERED_KEY in data:
        return
    data[LETTERED_KEY] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    with open(path, "w", encoding="utf-8") as f:
        f.write(json.dumps(data, ensure_ascii=False) + "\n")


def registry_path(tier):
    return os.path.join(ROOT, tier, "rules", "registry.jsonl") if tier else \
        os.path.join(ROOT, "rules", "registry.jsonl")


def sections(relpath):
    """H2 / H3 見出しを (level, text, breadcrumb) で返す。 fenced code block 内は除外。"""
    out = []
    h2 = None
    with open(os.path.join(ROOT, relpath), encoding="utf-8") as f:
        lines = [line.rstrip("\n") for line in f]
    for line, infence in zip(lines, fence_states(lines)):
        if infence:
            continue
        if line.startswith("### "):
            text = line[4:].strip()
            out.append((3, text, f"{h2} > {text}" if h2 else text))
        elif line.startswith("## "):
            h2 = line[3:].strip()
            out.append((2, h2, h2))
    return out


def first_commit_of(relpath, heading):
    """その見出しの行が最初に現れた commit (= 本文の同じ語は数えない)。 履歴に無ければ None。"""
    # git の拡張正規表現なので、 re.escape でなく効く記号だけを逃がす
    line = r"^#{2,3}[[:space:]]+" + re.sub(r"([\\.^$*+?()\[{|])", r"\\\1", heading) + r"[[:space:]]*$"
    args = ["git", "log", "--diff-filter=AM", "--format=%h\t%ad\t%s", "--date=short",
            "--pickaxe-regex", "-S", line, "--", relpath]
    try:
        r = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None
    lines = [ln for ln in r.stdout.strip().split("\n") if ln.strip()]
    parts = lines[-1].split("\t", 2) if lines else []
    if len(parts) != 3:
        return None
    return {"born_commit": parts[0], "born_date": parts[1], "born_subject": parts[2]}


def born_of(relpath, heading):
    """節の生まれ。 履歴に無い節 (= 台帳と同じ commit に入る) は今日の日付で、 commit は次の組み直しが埋める。

    file の誕生では代替しない (= 新しい節が古く出て、 rule-hits-summary.py --drift の比べが狂う)。
    """
    return first_commit_of(relpath, heading) or {
        "born_commit": "", "born_date": datetime.date.today().isoformat(), "born_subject": ""}


def match_moved(gone: list[dict], found: Iterable[tuple[str, str]], new: list[tuple[str, str]]
                ) -> tuple[dict[tuple[str, str], dict], list[str]]:
    """別の file へ移った節を、 見出しの文で、 消える行と組にする。

    gone は今回の走査で消える行、 found は階層に今在る節の (file, 見出し)、 new はそのうち台帳に行の無い物。
    返すのは (移った先の節 -> 引き継ぐ行) と、 消える行と新しい節の両方が在るのに組が決まらない見出し。
    """
    moves: dict[tuple[str, str], dict] = {}
    unclear: list[str] = []
    for heading in dict.fromkeys(text for _, text in new):
        rows = [r for r in gone if r["heading"] == heading]
        if not rows:
            continue
        places = [key for key in found if key[1] == heading]
        if len(rows) == 1 and len(places) == 1:
            moves[places[0]] = rows[0]
        else:
            unclear.append(heading)
    return moves, unclear


def load_registry(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return [json.loads(ln) for ln in f if ln.strip()]


def main():
    check_only = "--check" in sys.argv

    by_tier = {}
    for rel in target_files():
        by_tier.setdefault(tier_of(rel), []).append(rel)

    total_live = total_added = total_retired = 0
    notes = []
    problems = []

    for tier, files in sorted(by_tier.items()):
        path = registry_path(tier)
        rows = load_registry(path)
        letter = id_letter(tier)
        relettered = 0
        max_id = 0
        for r in rows:
            m = re.match(r"([A-Z]\d*)-(\d+)$", r["id"])
            if m:
                max_id = max(max_id, int(m.group(2)))
                if m.group(1) != letter:
                    r["id"] = f"{letter}-{m.group(2)}"
                    relettered += 1
        by_key = {(r["file"], r["heading"]): r for r in rows}

        found = {}
        for rel in files:
            for level, text, crumb in sections(rel):
                found.setdefault((rel, text), (level, crumb))  # 同一 file 内の同名見出しは 1 件として扱う

        gone = [r for key, r in by_key.items() if key not in found and not r.get("retired")]
        moves, unclear = match_moved(gone, found, [key for key in found if key not in by_key])
        moved = []
        for key, row in moves.items():
            old_file, heading = row["file"], row["heading"]
            # 生まれの空いた行は、 移る前の file の履歴から先に埋める (= 移した commit を生まれにしない)
            if not check_only and not row.get("born_commit") and (born := first_commit_of(old_file, heading)):
                row.update(born)
            del by_key[(old_file, heading)]
            row["file"] = key[0]
            by_key[key] = row
            moved.append((old_file, row))

        added, retired = [], []
        for (rel, text), (level, crumb) in found.items():
            row = by_key.get((rel, text))
            if row is None:
                max_id += 1
                row = {"id": f"{letter}-{max_id:04d}", "file": rel, "heading": text,
                       "path": crumb, "level": level, "retired": False}
                row.update(born_of(rel, text))
                by_key[(rel, text)] = row
                added.append(row)
            else:
                row["path"] = crumb
                row["level"] = level
                row["retired"] = False
                if not check_only and not row.get("born_commit") and (born := first_commit_of(rel, text)):
                    row.update(born)

        for key, row in by_key.items():
            if key not in found and not row.get("retired"):
                row["retired"] = True
                retired.append(row)

        live = [r for r in by_key.values() if not r.get("retired")]
        total_live += len(live)
        total_added += len(added)
        total_retired += len(retired)

        if check_only:
            if relettered:
                problems.append(f"registry: {relettered} ids carry another tier's letter (want {letter}-) → "
                                f"{os.path.relpath(path, ROOT)}")
            for old_file, r in moved:
                problems.append(f"registry: section moved (id {r['id']}) → "
                                f"{old_file} :: {r['heading']} (now in {r['file']})")
            for r in added:
                problems.append(f"registry: unregistered section → {r['file']} :: {r['heading']}")
            for r in retired:
                problems.append(f"registry: section gone (id {r['id']}) → {r['file']} :: {r['heading']}")
            continue

        body = "".join(json.dumps(r, ensure_ascii=False) + "\n"
                       for r in sorted(by_key.values(), key=lambda x: x["id"]))
        # 中身が変わらない台帳は書かない (= 全階層を毎回書き直すと、 この session が書けない階層まで触る)
        try:
            with open(path, encoding="utf-8") as f:
                if f.read() == body:
                    continue
        except OSError:
            pass
        # 変わる台帳は、 この session がその階層へ書けるかを入口の番人に訊いてから書く
        # (= 番人はこの script の中を読まない。 拒まれた階層は書かずに、 最後に失敗として返す)
        asked = subprocess.run([sys.executable, os.path.join(ROOT, ".tooling/lib/guard-may-write.py"), path])
        if asked.returncode == 1:
            problems.append(f"registry: not written (this session may not write there) → {os.path.relpath(path, ROOT)}")
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(body)
        if relettered:
            declare_lettered(path)
        notes += [f"移った節を引き継いだ: {r['id']} {old_file} → {r['file']}" for old_file, r in moved]
        notes += [f"移った節を引き継げなかった: {heading}" for heading in unclear]

    if check_only:
        if problems:
            for line in problems:
                print(line)
            print("run: python3 .tooling/rules/build-rule-registry.py")
            return 1
        print(f"registry: in sync ({total_live} live rules across {len(by_tier)} tiers)")
        return 0

    print(f"registry: {total_live} live rules across {len(by_tier)} tiers "
          f"({total_added} added, {total_retired} retired)")
    for line in notes + problems:
        print(line)
    return 1 if problems else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # fail-open (= 主処理を止めない)
        print(f"build-rule-registry: {e}", file=sys.stderr)
        sys.exit(0)
