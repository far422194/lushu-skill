# 视觉系统与组件配方
一套个人品牌站设计语言。 
本文件是**可复用的配方**，不是硬性规范——按内容需要取舍。
## 1、设计语言
	- 避免：渐变彩虹、多种阴影叠加、超过 3 种字体、强调色无语义地到处用。
## 2、页面结构（叙事节奏）：个人品牌站不要一上来就罗列技能
推荐顺序：
- **Hero** — 一句话定位 + 能力标签 + 照片，如有近况可以列出近况。
- **经历（时间轴）** — 按年份切换，每段收一句「那一刻我懂了」，比简历更有故事性
- **数字说话** — 善于提炼关键数字，滚动到位时数字滚动
- **完整的我** — 提炼用户多张身份卡，把经历拆成多个侧面
- **我能帮你** — 提炼用户提供的几件事 + 一个 30 秒自测（把「我能做什么」变成用户可参与的交互）
- **写给谁** — 提炼用户提供的几类目标用户 + 一句镜像 CTA
- **影像** — 可筛选 + 灯箱
- **联系** — 微信/邮箱等方式支持一键复制，如用户提供二维码，也可展示。

**核心原则**：每个区块只回答一个问题。自测、筛选、灯箱这类交互要用在「帮用户做判断」的地方，不要为了炫技。

## 3、首屏
- **主标题**用 `text-wrap: balance` 避免孤字：
- 注意用 `minmax(0, …)` 而不是裸 `fr`——否则网格项的最小内容宽度会撑破容器，造成横向溢出。
## 4、交互组件要点
- **时间轴 tab**：点击 + 方向键切换，`role="tablist"` / `aria-selected`，面板用 `hidden` 属性控制
- **滚动揭示**：`.reveal` + IntersectionObserver，`threshold: 0.05`、`rootMargin: '0px 0px -30px 0px'`；`prefers-reduced-motion` 时直接全部显示
- **影像筛选 + 灯箱**：灯箱支持方向键翻页、Esc 关闭；灯箱里的 `<img>` **不要留 `src=""`**，否则会白请求一次首页
- **一键复制**：优先 `navigator.clipboard`，失败回退 `execCommand('copy')`；复制后给 1.5 秒的「已复制」反馈
- **回到顶部**：滚动超过约 520px 才显示
- **移动端抽屉**：打开时锁 body 滚动，点链接后自动关闭
### 4.1、横向滚动容器：绝对不要用 scrollIntoView
窄屏下年份轨这类横向滚动条需要「让当前项居中」，**不要用 `scrollIntoView`**：
```
 // ❌ 错误：会连带滚动所有祖先容器，包括页面视口  
 btn.scrollIntoView({ block: 'nearest', inline: 'center', behavior: 'smooth' });
```

`scrollIntoView` 会滚动**每一个**可滚动的祖先容器，页面视口也是其中之一。结果是每次切换（以及页面初始化）整页都会被拉到那个区块的位置——表现就是「一进站就自己往下跳」。

更隐蔽的是：这类 bug 常常**只在窄屏出现**（因为居中逻辑包在 `innerWidth <= 900` 判断里），桌面端完全正常，只测桌面发现不了。

正确做法是只改容器自身的 `scrollLeft`：
```
// ✅ 正确：只动横向容器，不碰页面纵向滚动
function centerRail(btn) {
  const rail = document.querySelector('.timeline__rail');
  if (!rail || !btn) return;
  const railRect = rail.getBoundingClientRect();
  const btnRect = btn.getBoundingClientRect();
  const target = rail.scrollLeft
    + (btnRect.left - railRect.left)
    - railRect.width / 2
    + btnRect.width / 2;
  const max = rail.scrollWidth - rail.clientWidth;
  rail.scrollTo({
    left: Math.max(0, Math.min(target, max)),   // 必须 clamp，否则首尾项会滚出视野
    behavior: prefersReduced ? 'auto' : 'smooth'
  });
}
```

配套三条纪律：

**1.初始化不滚动**。切换函数加一个 `fromUser` 参数，只有用户点击/按键时才居中，初始化传 `false`：
```
function showStep(i, fromUser) { /* ... */ if (fromUser) centerRail(railBtns[cur]); }
showStep(0, false);   // 初始化
```

**2.`focus()` 要加 `preventScroll: true`**，否则聚焦元素同样会把页面滚过去。

 **3.横向容器要 clamp** 到 `[0, scrollWidth - clientWidth]`，否则第一项和最后一项会滚出视野。
`verify_site.cjs` 会检查「加载后 scrollY 是否为 0」，能抓到这类初始化自动滚动。

### 4.2、首屏末尾的提示元素在窄屏会落到屏外
「往下看」这类提示如果作为首屏的末尾普通元素，桌面端刚好装得下，但手机端首屏内容往往比视口高得多（实测 2030px vs 844px 视口），提示就落在屏外了。

窄屏下改成 `position: fixed` 固定在视口角落，滚动后淡出：
```
@media (max-width: 900px) {
  .scroll-hint {
    position: fixed; left: 16px; bottom: 16px; margin-top: 0;
    z-index: 40;
    padding: 7px 12px; border-radius: 999px;
    background: rgba(10, 12, 15, .78);
    border: 1px solid var(--line);
    backdrop-filter: blur(8px);
  }
  .scroll-hint.is-hidden { opacity: 0; visibility: hidden; pointer-events: none; }
}
```

位置要避开其他固定元素——右下角通常留给「回到顶部」按钮。改完用脚本确认它没有遮挡任何可点击元素。

## 5、交互组件要点
联系方式、姓名等易变内容不要散落在 HTML 里。在 JS 顶部放一个配置对象，由脚本渲染：

```
const SITE_CONFIG = {
  contacts: [
    { ico: '💬', label: '微信', value: 'xxx', copy: true },
    { ico: '✉️', label: '邮箱', value: 'x@y.com', copy: true, mailto: true }
  ],
  contactNote: ''   // 全部填好后置空
};
```

这样用户以后改联系方式只需改一处；`placeholder: true` 标记可用来在页面上提示「待填写」。