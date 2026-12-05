# 一次性补丁：charge_deployment() 不再二次 sync_carried_gear()，
# 否则调用方先按界面算好的费用会跟实际扣款差一份部署物的钱（SMOKE 已报）。
import io

p = 'scripts/game/game_state.gd'
lines = io.open(p, encoding='utf-8').read().splitlines()
for i, l in enumerate(lines):
    if l.startswith('func charge_deployment() -> bool:'):
        # 函数体固定是 3 行：注释 + sync + return
        assert 'sync_carried_gear()' in lines[i + 2], lines[i + 2]
        lines[i + 1] = '\t# 不在这里重算携带数量：_deploy() 已经同步过一次，'
        lines[i + 2] = '\t# 再同步会把调用方先算好的预估费用改掉（SMOKE 报过差一份部署物的钱）。'
        lines[i + 3] = '\treturn spend(deployment_cost())'
        break
else:
    raise SystemExit('charge_deployment not found')
io.open(p, 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
print('patched')
