# M4 工作流补齐（G-04 / G-05 / G-08）

**日期**：2026-12-08
**分支**：`feat/m4-workflow`（基于 `origin/main` @ `40af295`）
**范围**：G-04 回收站与轻项目化、G-05 导出模板、G-08 主题妆容库；G-06 液化背景线修复延后。

---

## 1. G-04 回收站（软删除 + 30 天）与轻项目化

### 设计

- `FolderCatalog` 增加可选 `trash` / `project`，旧 `version=3` 目录索引缺字段时解码为 `nil`，不改磁盘文件名与原子写。
- `TrashBin` 只记录相对路径与删除时间，**不移动、不删除原图**。
- 30 天保留：`TrashRetention.isExpired` 以“恰好 30 天”为过期边界，`remainingDays` 向上取整。
- 过期或用户“清空”时，记录进入 `purgedPaths` 墓碑并保持隐藏；原图仍在原目录，不会因重扫而重新出现在资料库。
- `AppModel` 保留完整 `photos`，新增 `libraryPhotos` 按 `hiddenPaths`（活动回收站 + 墓碑）过滤；批量导出、自动挑图、全选、计数与进度统一使用 `libraryPhotos`，`visiblePhotos` 再叠加会话筛选。
- catalog 写入收敛到串行队列；移入/恢复/清空/重命名前取消待执行防抖保存，并从磁盘最新 catalog 合并当前评级等属性，避免旧快照覆盖回收站或项目字段。切换资料库时清空缓存 catalog 与隐藏集合。
- 打开回收站或恢复前执行过期清理；已过期记录转墓碑并拒绝恢复。
- 轻项目化只做“目录即项目 + 可编辑显示名”（`ProjectRecord`），不改目录名、不引入数据库。

### 验收

- 移入/恢复/重复移入刷新删除时间；29 天 23 小时未过期、恰好 30 天过期。
- 清空与过期后照片保持隐藏；原图未被移动或删除。
- 旧 catalog JSON 解码为 `trash=nil` / `project=nil`。

---

## 2. G-05 导出模板

### 设计

- `ExportTemplate` 为应用级 JSON（`Application Support/PhotoAtelier/export-templates.json`），不写入 Recipe，不影响配方版本与像素。
- `ExportTemplatePreset.quick`：JPEG、sRGB、品质 0.90、长边 2048、移除隐私元数据；`custom` 使用当前输出设置。
- 应用模板时复制导出字段，但**保留目标 `recursive`**（目录扫描行为不属于模板）。
- 校验：名称 1...40 字符、大小写不敏感去重、最多 50 个、quality/resize/suffix/文件名模板/watermark/delivery 边界；保存为原子写。图片水印本地路径属于用户配置，可能随模板持久化，但不含照片像素或照片自身路径。

### 验收

- 模板 Codable 往返、保存/加载/更新/删除可重放。
- 快速档字段精确；应用后 `recursive` 不变。
- 空名/超长/重名/超量被拒绝。

---

## 3. G-08 主题妆容库

### 设计

- 4 个主题（清透裸妆、日常通勤、复古港风、夜宴）由现有 `MakeupSettings` 组合而成，属于 UI 宏，**不新增配方字段、不改版本门禁**。
- `MakeupThemeMath.interpolated` 对颜色与数值逐项插值：0% 精确保留当前值、100% 精确等于主题；强度与颜色 clamp，`cheekRadius` 限定 0.2...1.0。
- 套用经 `performUndoableEdit` 包裹一次 `updateMakeup`，整套为一步撤销；多人分人仍走原 `updateMakeup` 路由。状态文案只在确实压入撤销栈时提示可撤销。

### 验收

- 4 个主题非中性且互不相同；0%/100%/50% 插值契约成立。
- 反查命中、容差边界、默认妆容无匹配；两个主题等距的中间态返回 `nil`（自定义），不误标为第一个主题。

---

## 4. 验证

- PhotoCore 全量 `swiftc -typecheck` / `-emit-module`：通过。
- PhotoAtelier 全量 `swiftc -typecheck`（基于本分支重建的 PhotoCore 模块）：通过。
- 行为探针 `/tmp/m4probe`（临时，不入库）：**22/22 PASS**，覆盖墓碑隐藏、30 天边界、模板快速档与 `recursive` 保留、模板存储去重、妆容主题 0/50/100% 插值。
- `swift test` 仍未在本机执行（无 XCTest/Xcode），893 项全量交远端 CI。

---

## 5. 延后项

- **G-06 液化背景线修复**：需要新增配方参数并引入 v35 门禁；当前分支基于 v33，M3 的 v34 尚在 PR #24 待合并。为避免版本号跳跃与重复门禁，待 M3 合入后单独开分支实现。
- GUI 冒烟未执行；回收站/模板/主题面板的窄侧栏视觉密度待人工评审。
