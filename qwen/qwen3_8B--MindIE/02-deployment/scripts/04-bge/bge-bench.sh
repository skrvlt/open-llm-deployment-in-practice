#!/bin/bash
# bge-bench.sh — BGE性能比照: MindIE vs vLLM镜像 × 8/16/48线程 (共6组)
# 结果追加至 /tmp/bge-bench-result.txt; nohup后台跑,防ssh会话超时(坑#7)
RES=/tmp/bge-bench-result.txt
: > $RES
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'
VIMG='vllm-ascend:v0.23.0.post1-310p'
MODEL=/opt/llm/models/bge-large-zh-v1.5

python3 - <<'PYEOF'
import json
open('/tmp/bench-single.json','w').write(json.dumps(
    {"texts":["涡轮叶片的材料选择需要考虑哪些因素"]}, ensure_ascii=False))
texts = ["叶片高温合金材料性能指标说明第%d部分：镍基单晶合金在高温环境下保持良好蠕变强度，是涡轮叶片首选材料，其再结晶温度与定向凝固工艺参数密切相关，同时需要考虑涂层系统的热障性能匹配"%i for i in range(16)]
open('/tmp/bench-b16.json','w').write(json.dumps({"texts":texts}, ensure_ascii=False))
PYEOF

bench() { # $1标签 $2镜像 $3线程 $4端口
  local TAG=$1 IMG=$2 TH=$3 PORT=$4
  docker rm -f bge-bench >/dev/null 2>&1
  docker run -d --name bge-bench --network=host --entrypoint bash \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
    -v /opt/llm/models:/opt/llm/models:ro \
    -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
    "$IMG" -c "export LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:\$LD_LIBRARY_PATH; python3 /bge-serve.py --model $MODEL --host 127.0.0.1 --port $PORT --threads $TH" >/dev/null \
    || { echo "$TAG 容器启动失败" >> $RES; return; }
  local ok=0 i T
  for i in $(seq 1 40); do
    curl -s --max-time 3 http://127.0.0.1:$PORT/health >/dev/null 2>&1 && { ok=1; break; }
    sleep 5
  done
  [ $ok -eq 1 ] || { echo "$TAG ❌未就绪" >> $RES; docker rm -f bge-bench >/dev/null 2>&1; return; }
  for w in 1 2 3; do
    curl -s --max-time 120 -X POST http://127.0.0.1:$PORT/embed -H "Content-Type: application/json" -d @/tmp/bench-single.json >/dev/null
  done
  local S1=0 S2=0
  for i in 1 2 3 4 5; do
    T=$(curl -s --max-time 120 -X POST http://127.0.0.1:$PORT/embed -H "Content-Type: application/json" -d @/tmp/bench-single.json -o /dev/null -w "%{time_total}")
    S1=$(python3 -c "print($S1+$T)")
  done
  T=$(curl -s --max-time 600 -X POST http://127.0.0.1:$PORT/embed -H "Content-Type: application/json" -d @/tmp/bench-b16.json -o /dev/null -w "%{time_total}")
  S2=$(python3 -c "print($T)")
  python3 -c "print('%-10s threads=%-2s | 单句均值 %7.1f ms | batch16 %9.1f ms' % ('$TAG', $TH, $S1/5*1000, $S2*1000))" >> $RES
  docker rm -f bge-bench >/dev/null 2>&1
  echo "[$(date +%T)] done: $TAG threads=$TH" >> $RES
}

echo "==== BGE基准矩阵开始 $(date +%T) | 单句=18字问题×5轮均值, batch16=60字×16条×1轮 ====" >> $RES
bench mindie  $MIMG 8  18001
bench mindie  $MIMG 16 18001
bench mindie  $MIMG 48 18001
bench vllm    $VIMG 8  18001
bench vllm    $VIMG 16 18001
bench vllm    $VIMG 48 18001
echo "==== 全部完成 $(date +%T) ====" >> $RES
