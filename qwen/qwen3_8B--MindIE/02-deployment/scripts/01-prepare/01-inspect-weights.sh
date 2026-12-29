#!/bin/bash
# m1-inspect.sh — 权重内部结构预检:定性是否MindIE原生W8A8SC
M=/opt/llm/models/Qwen3-8B
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 模型config.json全文(查quantize字段) ════"
cat $M/config.json

echo
echo "════ 2. description.json 键型统计 ════"
python3 -c "
import json
d = json.load(open('$M/quant_model_description.json'))
from collections import Counter
suffix = Counter(k.rsplit('.',1)[-1] for k in d if k != 'model_quant_type')
print('键后缀分布:', dict(suffix))
has_index = [k for k in d if k.endswith('.index')]
has_info  = [k for k in d if k.endswith('.info')]
print('index键数:', len(has_index), ' info键数:', len(has_info))
"

echo
echo "════ 3. safetensors权重头检查(容器内python) ════"
docker run --rm -v $M:$M:ro --network=none \
  --device /dev/davinci0 --device /dev/davinci_manager \
  --device /dev/devmm_svm --device /dev/hisi_hdc \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /usr/local/dcmi:/usr/local/dcmi:ro \
  -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro \
  -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
  "$MIMG" python3 -c "
from safetensors import safe_open
import collections
with safe_open('$M/model-rank-0-part-0.safetensors', 'np') as f:
    keys = list(f.keys())
    print('tensor 总数:', len(keys))
    kinds = collections.Counter(k.rsplit('.',1)[-1] for k in keys)
    print('键名后缀分布:', dict(kinds))
    for probe in ['model.layers.0.self_attn.q_proj.weight', 'model.embed_tokens.weight', 'lm_head.weight']:
        if probe in keys:
            s = f.get_slice(probe)
            print(f'{probe}: shape={s.get_shape()} dtype={s.get_dtype()}')
    idx = [k for k in keys if k.endswith('.index') or k.endswith('.info')]
    print('压缩索引键(index/info):', len(idx), idx[:3] if idx else '(无)')
" 2>&1 | grep -vE "Warning|Authorized|^\+|Unable to find|Proceeding"
echo "════ 预检完毕 ════"
