# 8000 端口 LLM API 契约（MindIE / OpenAI 兼容）

> 端点 `http://<HOST_IP>:8000/v1`，无鉴权（内网）；只承诺已实测冻结的部分。流式/tools 未验证不承诺。
> 实测环境：MindIE 2.3.0 + Qwen3-8B-w8a8s-310，310P 单芯。

## 接口

| 方法 | URL | 说明 |
|---|---|---|
| GET | `/v1/models` | 探活，返回 `{"data":[{"id":"Qwen3-8B"}]}` |
| POST | `/v1/chat/completions` | 生成（OpenAI 兼容）|

## 请求约定

| 字段 | 约定 |
|---|---|
| `model` | 逐字 `Qwen3-8B` |
| `messages` | OpenAI 角色 system/user/assistant；多轮=全量历史回传（服务端无状态）|
| `/no_think` | 追加在**最后一条 user 消息尾部**（关 thinking 软开关）；不追加=模型先输出思考 |
| `temperature` / `top_p` | 推荐 0.1 / 0.8 |
| `max_tokens` | ≤1024（引擎硬顶 maxIterTimes）|
| `stream` | false（流式未验证不承诺）|

**剥壳**（调用方责任）：
```python
ans = re.sub(r"<think>.*?</think>", "", content, flags=re.S).strip()
```

## 硬限制（实测）

| 限 | 值 | 超界行为 |
|---|---|---|
| 输入 token | 7168 | **HTTP 424** + 错误体（不截断）|
| 输出 token | 1024 | 到顶即停 |
| 输入+输出 | 8192 | 同 424 |
| 换算 | 中文混排 ≈ **0.72 token/字**；800 tok ≈ 1351 字 | — |

错误体样例：
```json
{"error":"Failed to enqueue inferRequest. This model's maximum input ids length cannot be greater than 7168,the input ids length is 25213","error_type":"Generation Error"}
```

## 性能包络（310P 单芯基准）

| 项 | 值 |
|---|---|
| decode | **13.7 tok/s**（73ms/tok）；prefill 91ms |
| 显存 | 17,389 / 21,525 MB（80.8%），空闲/推理中恒定 |
| 并发 | 4 路同发全 200（~3.0–3.6s / 60 token）|
| 多轮 | 60 轮历史（2550 tok）总耗时 ~3.8s（prefill 斜率 ~0.7ms/tok）|
| usage 扩展 | `reasoning_tokens`、`queue_wait_time`/`batch_size` 为 MindIE 扩展，勿当 OpenAI 标准解析 |

## 变更管理

1. 配置冻结窗口：验收/联调期不改 config、不重启。
2. 变更路径：改宿主机 `<config>` → `docker restart mindie-llm`（**~60–90s 中断**）→ 提前通知消费方。
3. 整机 reboot 自愈 ~90s（验证 ×3）。

## 不承诺（避免误用）

| 项 | 状态 |
|---|---|
| tools / function call | MindIE 文档称支持 Qwen3 系列+300I Duo（Hermes parser），但本机未探针验证 |
| 流式（stream=true）| 未验证 |
| 多模态 / LoRA | 未部署 |
| 8100/8101 BGE 服务接口 | 属于 rag 栈内部，不在本契约 |
