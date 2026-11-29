---
title: Office 文書 (pptx / docx / xlsx) で操作者が編集中の可能性ならエージェントの上書き厳禁
description: Office GUI アプリの編集 file をメモリ保持仕様による消失事故防止
updated: 2026-11-30
when_to_use: pptx / docx / xlsx / xlsm の編集 / 上書きを始める直前 / 操作者と共同編集中
stable: true
owner: template
---



# Office 文書 = 別名で素材出し (2026-06-02 確定、pptx 編集消失事件)

Office GUI アプリは編集中 file をメモリ保持、エージェントが同 path 上書きすると操作者が次の保存・再ロード・閉じる時に編集全消失。

## 運用

- エージェントは v2/v3 等別名で素材出し、操作者が GUI でコピペ取込
- 「もう一回」でも編集中ならば別名優先
- **適用 = Office GUI で開かれてる類のみ**、ソース / 設定 / Markdown / IDE 開きは通常通り OK。IDE は file watch で自動再読込するためである
- 他ドメイン (動画 / 3D ツール 等) で同種事故出たら拡張
