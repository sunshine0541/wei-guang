<template>
  <div class="wg-page">
    <div class="tip">
      <AdminIcon name="alert" :size="14" />
      <span>修改保存后即时生效（含运行中业务），无需重启；数值按「取值范围」校验。</span>
    </div>

    <div class="filter-card">
      <div class="wg-chips config-chips">
        <button class="wg-chip" :class="{ active: !activeGroup }" @click="activeGroup = ''">
          全部
          <span class="chip-count">{{ list.length }}</span>
        </button>
        <button
          v-for="group in groups"
          :key="group.key"
          class="wg-chip"
          :class="{ active: activeGroup === group.key }"
          @click="activeGroup = group.key"
        >
          {{ group.label }}
          <span class="chip-count">{{ group.count }}</span>
        </button>
      </div>
      <div class="filter-row">
        <el-input v-model="keyword" class="kw-input" placeholder="搜索配置项或说明" clearable />
        <span class="result-hint">当前显示 {{ filtered.length }} 项</span>
      </div>
    </div>

    <div class="config-panel" v-loading="loading">
      <template v-if="visibleGroups.length">
        <section v-for="group in visibleGroups" :key="group.key" class="config-group">
          <div class="group-head">
            <span class="group-title">{{ group.label }}</span>
            <span class="group-count">{{ group.rows.length }} 项</span>
            <span class="group-desc">{{ group.desc }}</span>
          </div>
          <div class="config-grid-head">
            <span>配置项</span>
            <span>当前值</span>
            <span>默认值 / 取值范围</span>
            <span>更新时间</span>
            <span>操作</span>
          </div>
          <div v-for="row in group.rows" :key="row.key" class="config-row">
            <div class="config-main">
              <div class="config-desc" :title="row.description">{{ row.description }}</div>
              <span class="config-key" :title="row.key">{{ row.key }}</span>
            </div>
            <div class="config-value" :class="{ 'is-long': isLongValue(row.value) }">{{ row.value }}</div>
            <div class="config-meta">
              <span>默认 <b>{{ row.defaultValue }}</b></span>
              <span class="meta-sep">·</span>
              <span>范围 {{ row.valueRange }}</span>
            </div>
            <span class="config-updated">{{ formatShort(row.updatedAt) }}</span>
            <span class="wg-link" @click="openEdit(row)">编辑</span>
          </div>
        </section>
      </template>
      <div v-else-if="!loading" class="config-empty">没有匹配的配置项</div>
    </div>

    <el-dialog v-model="dialogVisible" :title="`编辑配置 · ${current?.key || ''}`" width="520px">
      <el-form label-width="84px">
        <el-form-item label="说明">
          <span class="muted">{{ current?.description }}</span>
        </el-form-item>
        <el-form-item label="当前值">
          <span class="muted">{{ current?.value }}</span>
        </el-form-item>
        <el-form-item label="取值范围">
          <span class="muted">{{ current?.valueRange }}</span>
        </el-form-item>
        <el-form-item label="新值" required>
          <el-input v-model="newValue" placeholder="输入新值，保存后即时生效" @keyup.enter="submit" />
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="saving" @click="submit">保存并生效</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { ElMessage } from 'element-plus'
import AdminIcon from '../components/AdminIcon.vue'
import { listConfigs, updateConfig } from '../api/admin'
import { formatShort } from '../utils/format'

const GROUP_RULES = [
  { key: 'order', label: '订单与求助', desc: '超时、紧急度、内容长度与求助规则', prefixes: ['order', 'urgency', 'help', 'content'] },
  { key: 'user', label: '用户与激励', desc: '微光值、积分、小憩与年长模式', prefixes: ['credit', 'points', 'light', 'elder'] },
  { key: 'ai', label: 'AI 与内容', desc: '模型、审核、通知与社区内容', prefixes: ['ai', 'community', 'notify'] },
  { key: 'risk', label: '风控与限流', desc: '限流、缓存、隐私、合规与风险保底', prefixes: ['risk', 'rate', 'cache', 'redis', 'privacy', 'compliance', 'abuse'] },
  { key: 'system', label: '系统与存储', desc: '存储、配置刷新与登录凭证', prefixes: ['storage', 'system', 'jwt'] }
]

const PREFIX_TO_GROUP = {}
GROUP_RULES.forEach((group) => {
  group.prefixes.forEach((prefix) => {
    PREFIX_TO_GROUP[prefix] = group.key
  })
})

function groupKeyOf(key) {
  const prefix = (key || '').split('.')[0]
  return PREFIX_TO_GROUP[prefix] || 'system'
}

const list = ref([])
const loading = ref(false)
const activeGroup = ref('')
const keyword = ref('')
const dialogVisible = ref(false)
const saving = ref(false)
const current = ref(null)
const newValue = ref('')

const groups = computed(() => {
  const counts = {}
  list.value.forEach((row) => {
    const key = groupKeyOf(row.key)
    counts[key] = (counts[key] || 0) + 1
  })
  return GROUP_RULES.filter((group) => counts[group.key]).map((group) => ({
    key: group.key,
    label: group.label,
    count: counts[group.key]
  }))
})

const filtered = computed(() => {
  const kw = keyword.value.trim().toLowerCase()
  return list.value.filter((row) => {
    if (activeGroup.value && groupKeyOf(row.key) !== activeGroup.value) {
      return false
    }
    if (!kw) return true
    return (row.key || '').toLowerCase().includes(kw) || (row.description || '').toLowerCase().includes(kw)
  })
})

const visibleGroups = computed(() =>
  GROUP_RULES.map((group) => ({
    ...group,
    rows: filtered.value.filter((row) => groupKeyOf(row.key) === group.key)
  })).filter((group) => group.rows.length)
)

function isLongValue(value) {
  return String(value || '').length > 18
}

async function load() {
  loading.value = true
  try {
    list.value = await listConfigs()
  } catch (e) {
    // 请求层已提示；保留旧列表
  } finally {
    loading.value = false
  }
}

function openEdit(row) {
  current.value = row
  newValue.value = row.value
  dialogVisible.value = true
}

async function submit() {
  const value = newValue.value.trim()
  if (!value) {
    ElMessage.warning('请输入新值')
    return
  }
  saving.value = true
  try {
    await updateConfig(current.value.key, value)
    ElMessage.success('已保存并即时生效')
    dialogVisible.value = false
    load()
  } finally {
    saving.value = false
  }
}

onMounted(load)
</script>

<style scoped>
.tip {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-bottom: 12px;
  padding: 10px 14px;
  border: 1px solid #ecd3ab;
  border-radius: 9px;
  background: #fbf0dc;
  color: #8a5f1e;
  font-size: 12px;
}

.filter-card {
  padding: 12px 16px;
  margin-bottom: 12px;
  border: 1px solid var(--wg-line);
  border-radius: 12px;
  background: var(--wg-panel);
}

.config-chips {
  flex-wrap: wrap;
  overflow: visible;
  gap: 8px;
}

.chip-count {
  margin-left: 4px;
  font-size: 10px;
  opacity: 0.7;
}

.filter-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-top: 12px;
}

.kw-input {
  width: 300px;
}

.result-hint {
  font-size: 11.5px;
  color: var(--wg-muted);
}

.config-panel {
  min-height: 160px;
  border: 1px solid var(--wg-line);
  border-radius: 12px;
  background: var(--wg-panel);
  overflow: hidden;
}

.config-group + .config-group {
  border-top: 1px solid var(--wg-line);
}

.group-head {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 12px 18px;
  border-bottom: 1px solid var(--wg-line-soft);
  background: #faf6ef;
}

.group-title {
  font-size: 13px;
  font-weight: 600;
  color: #3b342d;
}

.group-count {
  padding: 1px 7px;
  border-radius: 9px;
  background: #eee6da;
  color: #958777;
  font-size: 10.5px;
}

.group-desc {
  min-width: 0;
  overflow: hidden;
  color: #a09384;
  font-size: 10.5px;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.config-grid-head,
.config-row {
  display: grid;
  grid-template-columns: minmax(300px, 1fr) 140px 220px 110px 48px;
  align-items: center;
  gap: 12px;
  padding-right: 18px;
  padding-left: 18px;
}

.config-grid-head {
  padding-top: 8px;
  padding-bottom: 8px;
  border-bottom: 1px solid var(--wg-line-soft);
  color: #a09486;
  font-size: 10.5px;
  letter-spacing: 0.2px;
}

.config-row {
  padding-top: 9px;
  padding-bottom: 9px;
  border-bottom: 1px solid #f5efe7;
  transition: background-color 0.15s ease;
}

.config-row:last-child {
  border-bottom: 0;
}

.config-row:hover {
  background: #fbf7f0;
}

.config-main {
  min-width: 0;
}

.config-desc {
  overflow: hidden;
  color: #3d3730;
  font-size: 12.5px;
  font-weight: 500;
  line-height: 1.4;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.config-key {
  display: block;
  margin-top: 3px;
  overflow: hidden;
  color: #8c7b6a;
  font-family: Consolas, 'Courier New', monospace;
  font-size: 10.5px;
  line-height: 1.4;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.config-value {
  color: #3d3730;
  font-size: 13px;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  overflow-wrap: anywhere;
}

.config-value.is-long {
  font-size: 11.5px;
  font-weight: 500;
  line-height: 1.35;
}

.config-meta {
  color: #948777;
  font-size: 10.5px;
  line-height: 1.5;
}

.config-meta b {
  color: #716356;
  font-weight: 500;
}

.meta-sep {
  margin: 0 3px;
}

.config-updated {
  color: #9a8d7f;
  font-size: 10.5px;
  white-space: nowrap;
}

.config-empty {
  padding: 40px;
  color: #9a8d7f;
  font-size: 12px;
  text-align: center;
}

.muted {
  color: var(--wg-muted);
  font-size: 11.5px;
}
</style>
