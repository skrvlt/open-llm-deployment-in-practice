# 配置模板

| 文件 | 内容 |
|---|---|
| `mindie-config-8000.template.json` | MindIE 服务配置模板（已把模型路径替换为 `<MODEL_DIR>`）；外挂到容器 `mindie-service/conf/config.json`，权限必须 640 |
| `model-config-patch.md` | 权重目录 `config.json` 必打补丁（`quantize=w8a8s`、`torch_dtype=float16`）+ 服务配置改动要点 |
