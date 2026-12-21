# LongShot · 长截图

<div align="center">

**一个纯本地处理的 iOS 长截图与图片编辑工具**

把多张截图拼成一张长图、把录屏转成滚动长图、截取完整网页，并在图片上标注文字、箭头、框选与马赛克 —— 所有处理都在设备本机完成，不上传任何图片。

[![iOS](https://img.shields.io/badge/iOS-16%2B-blue?logo=apple)](https://www.apple.com/ios/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange?logo=swift)](https://swift.org)
[![Privacy](https://img.shields.io/badge/privacy-on--device-green)](https://www.apple.com/privacy/)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

</div>

---

## 界面预览

> 下图为根据界面源码绘制的示意图（非真实运行截图）。

| 主页 · 功能入口 | 相册多图拼接 |
| :---: | :---: |
| ![主页](docs/interface-home.svg) | ![相册拼接](docs/interface-stitch.svg) |

---

## 这是什么

LongShot 是一个专注"长截图"这一件事的 iOS 工具。它提供四条主要路径来满足不同的长图需求，并把标注编辑作为统一的后置能力。整个 App 不依赖任何服务端，图片数据始终留在设备本地。

## 功能特性

### 四种长图方式
- **相册多图拼接**：从相册按顺序选择最多 30 张截图，纵向拼成一张长图，实时显示长图高度；支持预览、编辑、保存。
- **录屏转长图**：配合屏幕录制扩展，把一段滚动录屏自动合成为滚动长图（逐帧特征提取 + 重叠拼接）。
- **网页长截图**：输入网址，加载完整页面并截取整页长图。
- **图片编辑**：选择单张图片直接进入标注编辑器。

### 图片标注编辑器
- 添加**文字、箭头、框选、马赛克**。
- 支持双指缩放与拖动，精细调整标注位置。
- 编辑完成后可直接保存到相册。

### 隐私优先
- 所有拼接、识别、编辑都在本机完成。
- 不上传任何图片，不需要账号，不申请网络权限。

## 界面导览

主界面是一个简洁的列表，顶部「长截图」分组下列出四个入口：

| 入口 | 说明 |
| --- | --- |
| 相册多图拼接 | 选多张截图按顺序拼接 |
| 录屏转长图 | 把滚动录屏合成一张长图 |
| 网页长截图 | 截取完整网页 |
| 图片编辑 | 选一张图直接标注 |

选择截图后，App 会显示已选数量与长图高度，点「开始拼接」生成结果，随后可预览、编辑或保存到相册。

## 快速开始

用 Xcode 打开 `LongShot.xcodeproj`，选择目标设备编译运行。

- `LongShot` 主 App target —— 提供四个功能入口与编辑器。
- `Broadcast` 屏幕录制扩展 target —— 负责录屏转长图的帧采集。

**录屏转长图用法**：先在 App 内授权相册读写，系统设置中开启屏幕录制并选择 LongShot；录制滚动页面后结束录制，回到 App 即可在录屏转长图流程中合成。

## 项目结构

```
LongShot/
├── LongShot.xcodeproj/     # 主 App 工程
├── Broadcast.xcodeproj/    # 录屏扩展工程
├── LongShot/
│   ├── Sources/
│   │   ├── LongShotApp.swift     # 主页与入口
│   │   ├── AlbumStitchView.swift # 相册拼接界面
│   │   ├── AlbumStitcher.swift   # 相册拼接逻辑
│   │   ├── VideoStitchView.swift # 录屏转长图界面
│   │   ├── Stitcher.swift        # 录屏帧拼接核心
│   │   ├── WebShotView.swift     # 网页长截图
│   │   ├── EditorView.swift      # 标注编辑器（文字/箭头/框选/马赛克）
│   │   ├── CropScreen.swift      # 裁剪
│   │   └── PhotoGridPicker.swift # 网格选图
│   └── Assets.xcassets/    # 图标与颜色
└── Broadcast/
    └── SampleHandler.swift # 录屏帧采集
```

## 免责声明

本项目为技术学习与个人使用而整理。请勿用于侵犯他人隐私或未经授权的内容处理。作者不对使用本项目产生的任何后果负责。

## License

MIT
