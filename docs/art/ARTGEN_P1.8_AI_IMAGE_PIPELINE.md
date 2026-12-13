# ARTGEN P1.8：AI 图像生成接入层与素材导入规范

状态：P1.8a 请求协议与首个室内素材任务模板已提交；P1.8b 外部 PNG 导入验证器及自动化测试已提交，等待当前 CI 验证。尚未连接在线图像生成服务。

## 1. 目标

让 ARTGEN 接收外部 AI 图像模型生成的 PNG，并以统一任务描述、暂存目录、机器检查、人工审查和来源记录进行管理。第一步采用 provider-neutral（不绑定供应商）的输入协议。

## 2. 当前实现边界

- 已有：Profile / Recipe、固定种子程序化生成器、输出验证器、JSON 运行报告、预览板。
- 已实现：AI 任务请求 JSON 约定、室内素材任务模板、PNG 导入验证器。
- 导入验证器检查：任务 ID 与清单一致、暂存路径约束、每项素材是否齐全、文件名安全、PNG 可解码、精确尺寸、alpha 通道与实际透明像素、非空图、SHA-256、来源与许可字段。
- 已新增验证器自动化测试：正常导入、哈希错误、尺寸错误、正式目录路径、许可字段缺失、路径穿越。
- 尚未实现：在线图像模型 API 连接、密钥管理、模型参数提交、自动生成、自动重试、费用统计、模型回调。
- 已实现：预览板 AI Import 区域，按请求模板列出八项素材、读取暂存 PNG 缩略图、显示尺寸/用途/文件状态，并可逐张记录未审查/人工通过/需要返工。审核记录保存在本机 user://artgen_ai_import_review.json。
- 已实现：预览板触发导入机器验证，读取 source_manifest.json，展示通过/失败摘要，并将完整验证报告保存到 user://artgen_ai_import_validation.json。
- 尚未实现：自动把外部 PNG 注册为游戏正式素材。

## 3. Provider-neutral 请求协议

每个任务包含 schema_version、request_id、asset_family、style_profile、canvas、deliverables、constraints、review 和 output_policy。请求文件描述“需要生成什么”，不代表模型已经生成文件。

## 4. 导入目录与 source_manifest

外部生成结果暂存到：
`res://artgen_preview/ai_import/<request_id>/`

每个文件使用 deliverable ID 命名，例如 `floor_wood.png`。source_manifest 的 files 数组每项至少记录：
- deliverable_id、filename；
- provider、model、model_version；
- prompt、generated_at；
- source、license、usage_rights；
- sha256。

验证器要求以上来源字段均非空。供应商不支持的 seed / negative_prompt 等参数可在清单中记录为 null 或补充字段；不得猜测模型或许可信息。

## 5. 机器检查边界

机器检查可以确认图片文件完整、尺寸正确、透明背景实际存在、来源信息齐全、哈希匹配和暂存路径安全。它不能判断美术是否好看、风格是否统一、轮廓是否自然、家具占地是否适配玩法；这些必须由人工审查。

当前路径检查拒绝不在指定暂存根目录的路径、路径穿越及不安全文件名。正式资源目录不会被写入。后续需进一步加强符号链接逃逸检测与多文件批次原子导入。

## 6. 人工审查清单

- 俯视角和透视符合项目视角；
- 像素簇边缘清晰，无模糊、抗锯齿和非预期渐变；
- 轮廓、明暗方向、材质纹理统一；
- 颜色符合 cozy_farm Profile；
- 放到 32px 网格与游戏摄像机缩放后可辨认；
- 地板/墙体等平铺素材边缘无缝；
- 家具占地、锚点、遮挡层级匹配玩法；
- 许可与来源允许项目内使用及发布。

## 7. 首个任务：室内基础素材

模板：`tools/art_generation/ai_requests/house_interior_set_v1.json`。首轮八张独立 PNG：木地板、木墙、带窗墙段、带门墙段、单人床、小桌、木椅、炉灶。模板是生成任务，不是已完成素材。

## 8. 后续实施顺序

- P1.8a：任务协议与模板（已提交）。
- P1.8b：导入验证器（已提交，等待 CI 结果）。
- P1.8c：预览板 AI Import 区域、缩略图、逐项审核状态与机器验证入口（已提交并通过 ARTGEN CI）。
- P1.8d：接入一个用户可用且获授权的图像生成 provider；密钥只能使用安全凭据，不写入仓库。
- P1.8e：生成、验证、人工审核、批准后由独立任务接入正式资源。

## 9. 验收口径

P1.8b 与 P1.8c 已在 Godot 4.7.2 headless ARTGEN CI 中通过：run 49113685110。该结果验证脚本可解析、预览板可启动及既有生成器/导入验证流程正常；尚未在 Android 真机上做界面验收。通过不代表已经调用图像模型，也不代表产生了正式游戏美术。
