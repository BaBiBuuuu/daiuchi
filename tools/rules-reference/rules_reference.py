"""役と点数の計算（Core/Sources/DaiuchiCore/Rules/）を、MIT の Python 版 mahjong と突き合わせる。

  python rules_reference.py generate <出力フォルダ> [--count 60000] [--seed 20261224]
      cases.jsonl（Swift に渡す手。答えは入っていない）と expected.jsonl（Python 版の答え）を作る
  python rules_reference.py compare <expected.jsonl> <actual.jsonl> <cases.jsonl>
      Swift 版（DaiuchiRulesCheck）の答えと比べる。1件でも違えば終了コード1

採ったルールと、照合の範囲は docs/design/rules-scoring.md。
"""

import argparse
import json
import random
import sys
from collections import Counter
from pathlib import Path

from mahjong.constants import AKA_DORAS, EAST
from mahjong.hand_calculating.fu import FuCalculator
from mahjong.hand_calculating.hand import HandCalculator
from mahjong.hand_calculating.hand_config import HandConfig, OptionalRules
from mahjong.meld import Meld

TERMINALS_AND_HONORS = [0, 8, 9, 17, 18, 26, *range(27, 34)]
GREEN = [19, 20, 21, 23, 25, 32]

# Python 版の役の名前 → Swift 版の Yaku
YAKU_NAMES = {
    "Riichi": "riichi", "Double Riichi": "doubleRiichi", "Ippatsu": "ippatsu", "Menzen Tsumo": "menzenTsumo",
    "Haitei Raoyue": "haitei", "Houtei Raoyui": "houtei", "Rinshan Kaihou": "rinshan", "Chankan": "chankan",
    "Pinfu": "pinfu", "Tanyao": "tanyao", "Iipeiko": "iipeikou", "Ryanpeikou": "ryanpeikou",
    "Yakuhai (haku)": "haku", "Yakuhai (hatsu)": "hatsu", "Yakuhai (chun)": "chun",
    **{f"Yakuhai (seat wind {w})": "seatWind" for w in ("east", "south", "west", "north")},
    **{f"Yakuhai (round wind {w})": "roundWind" for w in ("east", "south", "west", "north")},
    "Chiitoitsu": "chiitoitsu", "Sanshoku Doujun": "sanshokuDoujun", "Ittsu": "ittsuu", "Chantai": "chanta",
    "Toitoi": "toitoi", "San Ankou": "sanankou", "San Kantsu": "sankantsu", "Sanshoku Doukou": "sanshokuDoukou",
    "Honroutou": "honroutou", "Shou Sangen": "shousangen", "Honitsu": "honitsu", "Junchan": "junchan",
    "Chinitsu": "chinitsu", "Tenhou": "tenhou", "Chiihou": "chiihou", "Daisangen": "daisangen",
    "Suu Ankou": "suuankou", "Suu Ankou Tanki": "suuankouTanki", "Tsuu Iisou": "tsuuiisou",
    "Ryuuiisou": "ryuuiisou", "Chinroutou": "chinroutou", "Chuuren Poutou": "chuurenPoutou",
    "Daburu Chuuren Poutou": "junseiChuurenPoutou", "Kokushi Musou": "kokushiMusou",
    "Kokushi Musou Juusanmen Matchi": "kokushiMusou13", "Dai Suushii": "daisuushii",
    "Shousuushii": "shousuushii", "Suu Kantsu": "suukantsu",
}
DORA_NAMES = {"Dora": "dora", "Aka Dora": "redDora", "Ura Dora": "uraDora"}

LEVELS = {
    "": "none", "mangan": "mangan", "kiriage mangan": "mangan", "haneman": "haneman", "baiman": "baiman",
    "sanbaiman": "sanbaiman", "yakuman": "yakuman1",
    **{f"{n}x yakuman": f"yakuman{n}" for n in range(2, 7)},
}

# 連風牌の雀頭を2符にするルールは Python 版にない。
# そのときだけ、符の計算に渡す役牌の一覧から重なりを消して、同じ計算をさせる。
_calculate_fu = FuCalculator.calculate_fu
_double_wind_pair_fu = 4


def _patched_calculate_fu(hand, win_tile, win_group, config, valued_tiles=None, melds=None):
    if _double_wind_pair_fu == 2 and valued_tiles:
        valued_tiles = list(dict.fromkeys(valued_tiles))
    return _calculate_fu(hand, win_tile, win_group, config, valued_tiles, melds)


FuCalculator.calculate_fu = staticmethod(_patched_calculate_fu)


# ---- 手を作る ----

class Wall:
    """136枚の山から、同じ牌を2度使わないように取り出す"""

    def __init__(self, rng):
        self.rng = rng
        self.left = {k: rng.sample(range(k * 4, k * 4 + 4), 4) for k in range(34)}

    def has(self, kinds):
        return all(len(self.left[k]) >= n for k, n in Counter(kinds).items())

    def take(self, kinds):
        return [self.left[k].pop() for k in kinds]

    def any(self):
        return self.take([self.rng.choice([k for k in range(34) if self.left[k]])])[0]


def random_block(rng, wall, pool, sequence_rate):
    """pool の牌だけで、順子か刻子を1つ作る"""
    for _ in range(200):
        k = rng.choice(pool)
        if rng.random() < sequence_rate:
            if k >= 27 or k % 9 > 6 or not {k + 1, k + 2} <= set(pool):
                continue
            kinds = [k, k + 1, k + 2]
        else:
            kinds = [k] * 3
        if wall.has(kinds):
            return kinds
    return None


def standard_hand(rng, wall, blocks, pair, open_rate, kan_rate):
    """面子と雀頭から、手の内と副露を作る。できなければ None"""
    concealed, melds = [], []
    if not wall.has([k for b in blocks for k in b] + [pair] * 2):
        return None
    used = Counter([k for b in blocks for k in b] + [pair] * 2)
    concealed += wall.take([pair] * 2)
    for b in blocks:
        tiles = wall.take(b)
        if b[0] == b[1] and rng.random() < kan_rate and used[b[0]] == 3:
            form = rng.choice(["closedKan", "closedKan", "openKan", "addedKan"]) if open_rate else "closedKan"
            melds.append((form, tiles + wall.take([b[0]])))
        elif rng.random() < open_rate:
            melds.append(("pon" if b[0] == b[1] else "chi", tiles))
        else:
            concealed += tiles
    return concealed, melds


def make_hand(rng, wall, category):
    man = rng.randrange(3) * 9
    suit = list(range(man, man + 9))
    everything = list(range(34))
    open_rate = rng.choice([0, 0, 0.3, 0.7])
    kan_rate = rng.choice([0, 0, 0, 0.15, 0.6])

    def blocks_from(pool, rate, fixed=(), pair_pool=None):
        blocks = [list(b) for b in fixed]
        used = Counter(k for b in blocks for k in b)
        for _ in range(100):
            if len(blocks) == 4:
                break
            b = random_block(rng, wall, pool, rate)
            if b is None:
                return None
            if all(used[k] + n <= 4 for k, n in Counter(b).items()):
                blocks.append(b)
                used.update(b)
        pairs = [k for k in (pair_pool or pool) if used[k] <= 2]
        if len(blocks) < 4 or not pairs:
            return None
        return standard_hand(rng, wall, blocks, rng.choice(pairs), open_rate, kan_rate)

    if category == "any":
        return blocks_from(everything, rng.choice([0.2, 0.5, 0.8, 1.0]))
    if category == "sequences":      # 平和・三色同順・一盃口など
        start = rng.randrange(7)
        fixed = rng.choice([
            [],
            [[s + start + i for i in range(3)] for s in (0, 9, 18)],
            [[man + s + i for i in range(3)] for s in (0, 3, 6)],
            [[man + start + i for i in range(3)]] * 2,
        ])
        open_rate = rng.choice([0, 0, 0, 0.4])
        return blocks_from(list(range(27)), 1.0, fixed, everything)
    if category == "twinSequences":  # 二盃口・三連刻の形
        a, b = rng.randrange(27), rng.randrange(27)
        if a % 9 > 6 or b % 9 > 6:
            return None
        open_rate = kan_rate = 0
        fixed = [[a, a + 1, a + 2]] * 2 + [[b, b + 1, b + 2]] * 2
        if rng.random() < 0.3:
            fixed = [[a + i] * 3 for i in range(3)]
        return blocks_from(everything, 0.7, fixed)
    if category == "triplets":
        n = rng.randrange(9)
        fixed = rng.choice([[], [], [[n] * 3, [n + 9] * 3, [n + 18] * 3]])
        kan_rate = rng.choice([0, 0.2, 0.7])
        return blocks_from(everything, rng.choice([0, 0, 0.2]), fixed)
    if category == "oneSuit":
        return blocks_from(suit + rng.choice([[], list(range(27, 34))]), rng.choice([0.3, 0.7, 1.0]))
    if category == "outside":        # 混全帯・純全帯・混老頭・清老頭
        ends = [k for k in TERMINALS_AND_HONORS if k < 27]
        pool = rng.choice([TERMINALS_AND_HONORS, ends])
        fixed = []
        for _ in range(rng.choice([0, 1, 2, 3])):
            s = rng.randrange(3) * 9 + rng.choice([0, 6])
            fixed.append([s, s + 1, s + 2])
        return blocks_from(pool, 0, fixed)
    if category == "honors":         # 役牌・三元・四喜・字一色
        dragons = [[k] * 3 for k in (31, 32, 33)]
        winds = [[k] * 3 for k in (27, 28, 29, 30)]
        fixed = rng.choice([rng.sample(dragons, 2), dragons, rng.sample(winds, 3), winds, []])
        pair_pool = rng.choice([list(range(27, 34)), list(range(27, 31)), everything])
        rest = rng.choice([list(range(27, 34)), everything])
        return blocks_from(rest, 0.5 if len(rest) == 34 else 0, fixed, pair_pool)
    if category == "green":
        return blocks_from(rng.choice([GREEN, GREEN[:5]]), rng.choice([0, 0.4]))
    if category == "kans":           # 三槓子・四槓子
        open_rate, kan_rate = rng.choice([0, 0.5]), rng.choice([0.8, 1.0])
        return blocks_from(everything, rng.choice([0, 0.25]))
    if category == "concealedTriplets":
        open_rate, kan_rate = 0, rng.choice([0, 0.3])
        return blocks_from(everything, 0)
    if category == "pairs":
        pool = rng.choice([everything, everything, TERMINALS_AND_HONORS, list(range(27, 34)), suit,
                           suit + list(range(27, 34)), [k for k in everything if k not in TERMINALS_AND_HONORS]])
        kinds = rng.sample(pool, 7)
        return wall.take([k for k in kinds for _ in range(2)]), []
    if category == "thirteenOrphans":
        return wall.take(TERMINALS_AND_HONORS + [rng.choice(TERMINALS_AND_HONORS)]), []
    if category == "nineGates":
        return wall.take([man] * 3 + [man + 8] * 3 + [man + i for i in range(1, 8)] + [man + rng.randrange(9)]), []
    if category == "notWinning":     # 和了形を1〜2枚入れ替える（たまたま和了形のままのこともある）
        base = make_hand(rng, wall, rng.choice(["any", "sequences", "oneSuit", "pairs", "thirteenOrphans", "nineGates"]))
        if base is None:
            return None
        concealed, melds = base
        for _ in range(rng.choice([1, 1, 2])):
            concealed.pop(rng.randrange(len(concealed)))
            concealed.append(wall.any())
        return concealed, melds
    raise ValueError(category)


CATEGORY_WEIGHTS = {
    "any": 20, "sequences": 20, "twinSequences": 6, "triplets": 9, "oneSuit": 9, "outside": 8, "honors": 8,
    "green": 2, "kans": 4, "concealedTriplets": 3, "pairs": 6, "thirteenOrphans": 2, "nineGates": 2, "notWinning": 6,
}


def make_case(rng, number):
    while True:
        category = rng.choices(list(CATEGORY_WEIGHTS), CATEGORY_WEIGHTS.values())[0]
        wall = Wall(rng)
        hand = make_hand(rng, wall, category)
        if hand:
            break
    concealed, melds = hand
    rng.shuffle(concealed)
    is_open = any(form != "closedKan" for form, _ in melds)
    has_kan = any(form.endswith("Kan") for form, _ in melds)
    tsumo = rng.random() < 0.5
    riichi = "none" if is_open else rng.choices(["none", "riichi", "double"], [45, 45, 10])[0]
    ippatsu = riichi != "none" and rng.random() < 0.3

    circumstances = ["lastTile"]
    if tsumo and has_kan and not ippatsu:
        circumstances += ["afterKan"] * 3
    if not tsumo:
        circumstances.append("robbingKan")
    if tsumo and not melds and riichi == "none":
        circumstances.append("firstDraw")
    circumstance = rng.choice(circumstances) if rng.random() < 0.15 else "none"

    # 表示牌。高い手（三倍満・数え役満）も出るよう、ときどき手牌がドラになる牌を選ぶ
    own = [t // 4 for t in concealed + [t for _, m in melds for t in m]]
    lucky = rng.random() < 0.25

    def indicator():
        if lucky:
            targets = [k for k in range(34) if wall.left[k] and dora_of(k) in own]
            if targets:
                return wall.take([rng.choice(targets)])[0]
        return wall.any()

    indicator_count = rng.choices([0, 1, 2, 3, 4, 5], [5, 60, 15, 8, 6, 6])[0]
    use_red = rng.random() < 0.8
    return {
        "id": number,
        "category": category,
        "concealed": concealed,
        "melds": melds,
        "win": rng.choice(concealed),
        "tsumo": tsumo,
        "riichi": riichi,
        "ippatsu": ippatsu,
        "circumstance": circumstance,
        "round": rng.choices([27, 28, 29, 30], [45, 45, 5, 5])[0],
        "seat": rng.randrange(27, 31),
        "dora": [indicator() for _ in range(indicator_count)],
        "ura": [indicator() for _ in range(indicator_count)] if riichi != "none" or rng.random() < 0.1 else [],
        "honba": rng.choice([0, 0, 0, 1, 2, 3, 7]),
        "sticks": rng.choice([0, 0, 0, 1, 2, 4]),
        "red": use_red,
        # 半分は初期値のルール、残りは設定を1つずつ独立に変える
        "rules": {
            "openTanyao": True, "doubleYakuman": False, "kiriageMangan": False,
            "doubleWindPairFu": 4, "countedYakuman": "yakuman",
        } if rng.random() < 0.5 else {
            "openTanyao": rng.random() < 0.5, "doubleYakuman": rng.random() < 0.5,
            "kiriageMangan": rng.random() < 0.5, "doubleWindPairFu": rng.choice([2, 4]),
            "countedYakuman": rng.choice(["yakuman", "sanbaiman"]),
        },
    }


def dora_of(k):
    if k < 27:
        return k // 9 * 9 + (k + 1) % 9
    return 27 + (k - 26) % 4 if k < 31 else 31 + (k - 30) % 3


# ---- Python 版に計算させる ----

def reference(case):
    global _double_wind_pair_fu
    rules = case["rules"]
    _double_wind_pair_fu = rules["doubleWindPairFu"]
    forms = {"chi": (Meld.CHI, True), "pon": (Meld.PON, True), "openKan": (Meld.KAN, True),
             "addedKan": (Meld.SHOUMINKAN, True), "closedKan": (Meld.KAN, False)}
    melds = [Meld(forms[f][0], sorted(t), opened=forms[f][1]) for f, t in case["melds"]]
    circumstance, tsumo, dealer = case["circumstance"], case["tsumo"], case["seat"] == EAST
    config = HandConfig(
        is_tsumo=tsumo,
        is_riichi=case["riichi"] == "riichi",
        is_daburu_riichi=case["riichi"] == "double",
        is_ippatsu=case["ippatsu"],
        is_rinshan=circumstance == "afterKan",
        is_chankan=circumstance == "robbingKan",
        is_haitei=circumstance == "lastTile" and tsumo,
        is_houtei=circumstance == "lastTile" and not tsumo,
        is_tenhou=circumstance == "firstDraw" and dealer,
        is_chiihou=circumstance == "firstDraw" and not dealer,
        player_wind=case["seat"], round_wind=case["round"],
        kyoutaku_number=case["sticks"], tsumi_number=case["honba"],
        options=OptionalRules(
            has_open_tanyao=rules["openTanyao"], has_aka_dora=case["red"],
            has_double_yakuman=rules["doubleYakuman"], kiriage=rules["kiriageMangan"],
            kazoe_limit=HandConfig.KAZOE_LIMITED if rules["countedYakuman"] == "yakuman" else HandConfig.KAZOE_SANBAIMAN,
        ),
    )
    r = HandCalculator.estimate_hand_value(
        case["concealed"] + [t for m in melds for t in m.tiles], case["win"], melds=melds,
        dora_indicators=case["dora"], ura_dora_indicators=case["ura"], config=config)

    if r.error == HandCalculator.ERR_HAND_NOT_WINNING:
        return {"id": case["id"], "result": "notWinning"}
    if r.error == HandCalculator.ERR_NO_YAKU:
        return {"id": case["id"], "result": "noYaku"}
    if r.error:
        raise RuntimeError(f"手の作り方の誤り: {r.error} {case}")

    dora = dict.fromkeys(DORA_NAMES.values(), 0)
    yaku = []
    for y in r.yaku:
        if y.name in DORA_NAMES:
            dora[DORA_NAMES[y.name]] = y.han_closed
        else:
            yaku.append(YAKU_NAMES[y.name])
    c = r.cost
    limit = LEVELS[c["yaku_level"]]
    # Python 版は、切り上げ満貫を有効にすると、ふつうの満貫（3翻70符など）に段階の名前を付けない。
    # 支払いは正しいので、Python 版の支払いが満貫の額なら満貫とみなす
    mangan = 4000 if tsumo else 12000 if dealer else 8000
    if limit == "none" and rules["kiriageMangan"] and c["main"] == mangan:
        limit = "mangan"
    return {
        "id": case["id"], "result": "win", "yaku": sorted(yaku), "han": r.han, "fu": r.fu,
        "rawFu": sum(d["fu"] for d in r.fu_details or []), **dora, "limit": limit,
        "fromDiscarder": 0 if tsumo else c["main"] + c["main_bonus"],
        "fromDealer": c["main"] + c["main_bonus"] if tsumo and not dealer else 0,
        "fromEachNonDealer": c["additional"] + c["additional_bonus"] if tsumo else 0,
        "riichiSticks": c["kyoutaku_bonus"], "total": c["total"],
    }


# ---- 書き出しと比較 ----

def notation(tiles, red):
    def one(t):
        k = t // 4
        digit = 0 if red and t in AKA_DORAS else k % 9 + 1
        return f"{digit}{'mps'[k // 9]}" if k < 27 else f"{k - 26}z"
    return "".join(one(t) for t in tiles)


def for_swift(case):
    red = case["red"]
    out = {k: case[k] for k in ("id", "tsumo", "riichi", "ippatsu", "circumstance", "honba", "sticks", "rules")}
    out["concealed"] = notation(case["concealed"], red)
    out["melds"] = [{"form": f, "tiles": notation(t, red)} for f, t in case["melds"]]
    for key in ("win", "round", "seat"):
        out[key] = notation([case[key] if key == "win" else case[key] * 4 + 1], red)
    for key in ("dora", "ura"):
        out[key] = notation(case[key], red)
    return out


def require(name, counts, wanted, minimum):
    missing = {w: counts[w] for w in wanted if counts[w] < minimum}
    if missing:
        sys.exit(f"::error::照合の手が足りない（{name}、{minimum}件以上のはず）: {missing}")


def generate(args):
    rng = random.Random(args.seed)
    args.out.mkdir(parents=True, exist_ok=True)
    results, yaku, fu, limits, special = Counter(), Counter(), Counter(), Counter(), Counter()
    with open(args.out / "cases.jsonl", "w", encoding="utf-8") as cases, \
            open(args.out / "expected.jsonl", "w", encoding="utf-8") as expected:
        for n in range(args.count):
            case = make_case(rng, n)
            answer = reference(case)
            cases.write(json.dumps(for_swift(case)) + "\n")
            expected.write(json.dumps(answer) + "\n")
            results[answer["result"]] += 1
            if answer["result"] != "win":
                continue
            yaku.update(answer["yaku"])
            fu[answer["fu"]] += 1
            limits[answer["limit"]] += 1
            if "pinfu" in answer["yaku"] and "menzenTsumo" in answer["yaku"]:
                special["平和ツモ20符"] += answer["fu"] == 20
            if answer["han"] >= 13 and not (set(answer["yaku"]) & YAKUMAN):
                special["数え役満" if case["rules"]["countedYakuman"] == "yakuman" else "13翻以上を三倍満"] += 1
            wind = case["round"] == case["seat"] and Counter(t // 4 for t in case["concealed"])[case["seat"]] == 2
            if wind and "chiitoitsu" not in answer["yaku"] and "kokushiMusou" not in answer["yaku"]:
                special[f"連風牌の雀頭{case['rules']['doubleWindPairFu']}符"] += 1
            if case["rules"]["kiriageMangan"] and (answer["han"], answer["fu"]) in ((4, 30), (3, 60)):
                special["切り上げ満貫"] += 1
            if case["melds"] and all(f == "closedKan" for f, _ in case["melds"]):
                special["暗槓だけの門前"] += 1
            if any(f != "closedKan" for f, _ in case["melds"]):
                special["鳴いた手"] += 1
            if answer["redDora"]:
                special["赤五あり"] += 1
    print(f"手 {args.count} 件、種 {args.seed}")
    for name, counts in (("判定", results), ("役", yaku), ("符", fu), ("段階", limits), ("特別な手", special)):
        print(f"[{name}]", ", ".join(f"{k}={v}" for k, v in sorted(counts.items(), key=lambda x: str(x[0]))))

    # どの役・符・段階も、必ず確かめていることを保証する
    require("判定", results, ["win", "noYaku", "notWinning"], 500)
    require("役", yaku, set(YAKU_NAMES.values()), 10)
    require("符", fu, [0, 20, 25, *range(30, 111, 10)], 10)
    require("段階", limits, ["none", "mangan", "haneman", "baiman", "sanbaiman", "yakuman1", "yakuman2", "yakuman3"], 10)
    require("特別な手", special, [
        "平和ツモ20符", "数え役満", "13翻以上を三倍満", "連風牌の雀頭2符", "連風牌の雀頭4符", "切り上げ満貫",
        "暗槓だけの門前", "鳴いた手", "赤五あり"], 30)


YAKUMAN = {
    "tenhou", "chiihou", "daisangen", "suuankou", "suuankouTanki", "tsuuiisou", "ryuuiisou", "chinroutou",
    "chuurenPoutou", "junseiChuurenPoutou", "kokushiMusou", "kokushiMusou13", "daisuushii", "shousuushii", "suukantsu",
}


def compare(args):
    def load(path):
        with open(path, encoding="utf-8") as f:
            return [json.loads(line) for line in f]
    expected, actual, cases = load(args.expected), load(args.actual), load(args.cases)
    if len(expected) != len(actual) or not expected:
        sys.exit(f"::error::件数が合わない: Python {len(expected)} 件、Swift {len(actual)} 件")
    bad, fields = 0, Counter()
    for e, a, c in zip(expected, actual, cases):
        if e == a:
            continue
        bad += 1
        fields.update(k for k in e.keys() | a.keys() if e.get(k) != a.get(k))
        if bad <= 20:
            print("食い違い", json.dumps(c, ensure_ascii=False))
            for key in sorted(e.keys() | a.keys()):
                if e.get(key) != a.get(key):
                    print(f"  {key}: Python={e.get(key)} Swift={a.get(key)}")
    print(f"照合 {len(expected)} 件、食い違い {bad} 件")
    if bad:
        print("食い違った項目:", dict(fields))
        sys.exit("::error::Python 版と Swift 版の計算が食い違っている")


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(required=True)
    g = commands.add_parser("generate")
    g.add_argument("out", type=Path)
    g.add_argument("--count", type=int, default=60000)
    g.add_argument("--seed", type=int, default=20261224)
    g.set_defaults(run=generate)
    c = commands.add_parser("compare")
    c.add_argument("expected", type=Path)
    c.add_argument("actual", type=Path)
    c.add_argument("cases", type=Path)
    c.set_defaults(run=compare)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
