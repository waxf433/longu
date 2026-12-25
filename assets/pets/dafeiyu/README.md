# Built-in DeepSeek 大肥鱼 character

Source: https://github.com/1190fasheqi/dafeiyu-pet
Pinned version: 5b0e01856116bd2bae82df1f43c32faa5f056196
Upstream describes this as the community “DeepSeek V4 Pro 二创形象 鲸鱼娘·大肥鱼”.
This is a community character, not an official DeepSeek product or endorsement.

The source repository explicitly distributes the project under MIT; the complete
license is included alongside these assets. Original PNG bytes are unchanged:

- front.png: sprites/正面_306.png
- side.png: sprites/侧面_306.png (source faces left)
- back.png: sprites/背面_306.png

Dragonbone independently maps these three views to its Android movement states,
placing unscaled original pixels on a 386×386 transparent canvas for the
`shown-{front,side,back}.webp` display derivatives, and mirroring the display side
to a right-facing baseline. The still silhouette and foot line match the scale
of the motion poster. No PySide6 code,
AI chat credentials, remote services, or source-project executable behavior is included.

The Android 3D experiment also uses the three original PNGs as texture panels
on a locally authored articulated mesh. It does not use the separate 2D
motion pack as texture or animation data. The original files remain unchanged.

SHA-256:
front.png 662e1e5b31500604d0f30ca18e8eeea8f9713b11f73a1f5a14c3da34f21ef92d
side.png b4d1189b2f24496e17606ff9137b1b6de56f2398a3a8f147f013a6b26a963848
back.png ac54b5be1a589f840f9f4996590a083a6f32f2f3cb0cdbf653ec579f53b63007
