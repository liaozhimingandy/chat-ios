# 图标资源（App Icon 与页面图标）

本文说明 `chat-ios` 里图标放哪、怎么换、怎么校验。

## 资源从哪来

设计侧给的 iOS 图标在：

```
D:\temp\im\chat\app\icons\ios\AppIcon.appiconset
```

里面是图标站（icon.wuruihong.com）导出的完整尺寸集：`icon-20@2x` 到 `icon-1024`，共 17 张 PNG，
外加一份 `Contents.json`（`idiom: universal` + `platform: ios` 的新格式）。

这份资源**已经整份放进**仓库：

```
ChatIOS/Resources/Assets.xcassets/
├── Contents.json
└── AppIcon.appiconset/
    ├── Contents.json
    ├── icon-20@2x.png
    ├── icon-20@3x.png
    ├── icon-29@2x.png
    ├── icon-29@3x.png
    ├── icon-38@2x.png
    ├── icon-38@3x.png
    ├── icon-40@2x.png
    ├── icon-40@3x.png
    ├── icon-60@2x.png
    ├── icon-60@3x.png
    ├── icon-64@2x.png
    ├── icon-64@3x.png
    ├── icon-68@2x.png
    ├── icon-76@2x.png
    ├── icon-83.5@2x.png
    └── icon-1024.png
```

`ChatIOS/Resources` 已经在 target 的 sources 里（`project.yml` / `project-sdk.yml` 的
`sources: - path: ChatIOS`，只排除了两个 Info.plist），所以 Asset Catalog 会被自动编译进
`Assets.car`，不需要额外配置。

图标资源名由这个 build setting 指定（两个 spec 都已配置）：

```yaml
ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
```

`project.yml`（不链接 SDK 的兜底工程）里原本是空字符串，这会导致「图标明明在 catalog 里却没生效」，
现在两边都是 `AppIcon`。

## 换图标的正确姿势

1. 拿到新的图标导出（建议直接要 `.appiconset` 整包，或 1024 单图）。
2. 覆盖 `ChatIOS/Resources/Assets.xcassets/AppIcon.appiconset/` 下的同名文件。
3. 改完跑一次校验：

```bash
python3 scripts/check-icons.py
```

4. 本地 `xcodegen generate` + 构建（云主机上跑 `bash scripts/local-check.sh` 只能查资源层，编不了 SwiftUI）。

### 只有一张 1024 图怎么办

Xcode 14+ 支持「单尺寸 1024」，`Contents.json` 可以只留一项：

```json
{
  "images": [
    {
      "filename": "icon-1024.png",
      "idiom": "universal",
      "platform": "ios",
      "size": "1024x1024"
    }
  ],
  "info": { "version": 1, "author": "xcode" }
}
```

多尺寸那套（当前用的）同样有效，且能精确控制小尺寸渲染，不必为了「新格式」删掉现成文件。

### 硬性要求

- `icon-1024.png` 必须是 1024×1024，**不能带 alpha 通道**（App Store 上传会被拒）。
  `scripts/check-icons.py` 会直接读 PNG 的 IHDR / tRNS 判断，不依赖 Pillow。
- 每张图的实际像素 = `size × scale`，例如 `83.5x83.5` 的 `@2x` 必须是 167×167。
- 不要自己加圆角/阴影，iOS 统一处理。
- 深色、着色（tinted）图标：本套资源没提供变体，系统会按默认方式处理浅色图；
  需要专门效果时在 `Contents.json` 里补 `appearances` 条目并放对应文件。

### 图标不生效时按这个顺序查

1. `python3 scripts/check-icons.py` 是否有报错（尺寸/alpha/多余文件）。
2. `ASSETCATALOG_COMPILER_APPICON_NAME` 是否为 `AppIcon`。
3. `xcodegen generate` 之后，生成的 `.xcodeproj` 里 `Assets.xcassets` 是否在 target 的 Resources 阶段。
4. 模拟器/真机缓存：删掉 App 或 `rm -rf build/DerivedData` 再装。
5. 归档产物里验证：

```bash
/usr/bin/assetutil -I build/AIM.xcarchive/Products/Applications/AIM.app/Assets.car | grep -i appicon
```

## 页面图标（TabBar / 按钮）

`app/icons/ios` 目前**只有 App 图标**，没有页面图标，所以 App 内部仍然用 SF Symbols：
`ChatIOS` 里现有 51 处 `Image(systemName:)`，没有硬编码的资源名引用，替换时不会踩空。

后续如果要换页面图标，按下面的约定加，不要去改页面里的散装字符串：

```
ChatIOS/Resources/Assets.xcassets/Icons/
└── Tab/
    └── tab-message.imageset/
        ├── Contents.json
        ├── tab-message@2x.png
        └── tab-message@3x.png
```

矢量图（SVG/PDF）用单文件 + `preserves-vector-representation`：

```json
{
  "images": [{ "filename": "qr-scan.svg", "idiom": "universal" }],
  "info": { "author": "xcode", "version": 1 },
  "properties": { "preserves-vector-representation": true }
}
```

命名统一 kebab-case（`tab-message`、`qr-scan`），与 Android 的 `ic_xxx` 解耦；在
`ChatIOS/Components/Design/Icons.swift` 里集中成 `enum`，页面只引用常量，
这样后续再换图标只改一个文件。

Android 侧资源不能直接搬：

| Android | iOS | 说明 |
| --- | --- | --- |
| `mipmap-*dpi/ic_launcher.png` | `AppIcon.appiconset` | 尺寸档位换算成 `size@scale` |
| `ic_launcher_foreground` + `background`（自适应图标） | 无对应物 | 需要先合成一张去透明的 1024 方图 |
| `drawable/ic_xxx.xml`（VectorDrawable） | SVG/PDF | 路径语法不同，要重新导出 |
| `.9.png` | 不支持 | 用 resizable image / 自定义绘制代替 |

## CI 中的回归

`scripts/check-icons.py` 已经接进两处：

- 本地：`bash scripts/local-check.sh` 的最后一节；
- CI：`.github/workflows/ios-build.yml` 的 `gate` job（`Check icon assets` 步骤），
  ubuntu 上跑，1 秒级，图标坏了在编译之前就红。
