# 代打ちくん（iPhone アプリ）

リーチ麻雀で4人目が欠けたとき、iPhone が「代打ち」として1人分を打つアプリです。
カメラで手牌を見て、何を切るかを音と光で伝えます。開発中です。

| 場所 | 内容 |
|---|---|
| `App/` | アプリ本体（SwiftUI、iOS 26。プロジェクトは XcodeGen で作る） |
| `Core/` | 打牌の判断、役と点数の計算、自前の AI（Swift パッケージ） |
| `tools/tile-detector/` | 牌の検出モデルの学習・評価・変換の道具 |
| `tools/tile-classifier/` | 牌の種類を見分けるモデルの変換の道具 |
| `tools/recognition-test/` | アプリの認識のコードを Mac で試す道具 |
| `tools/rules-reference/` | 役と点数の計算を Python 版と照合する道具 |

```sh
swift test --package-path Core
mkdir -p App/BundledModel   # 認識モデルの置き場所（空でよい）
xcodegen generate --spec App/project.yml
```

牌を認識するモデルと学習用の写真は含みません。モデルなしでもビルドはできますが、カメラでの牌の読み取りは動きません。
コードの説明に出てくる `docs/` の設計メモも含みません。

## 権利

役と点数の計算は、Python のライブラリ [mahjong](https://github.com/MahjongRepository/mahjong)（MIT）を参考にしています。
ライセンスの全文は `Core/Sources/DaiuchiCore/Rules/RulesAttribution.swift` にあります。
それ以外の部分には、今のところ利用を許すライセンスを付けていません。
