// 按包名判断国内应用. 这些应用用不到代理, 不经过 VPN 时和关掉 VPN 一样快.

/// 以点结尾的匹配同一家的所有应用, 其余要求包名完全一致.
const _domestic = [
  'com.tencent.',
  'com.ss.android.',
  'com.bytedance.',
  'com.taobao.',
  'com.tmall.',
  'com.jingdong.',
  'com.jd.',
  'com.sankuai.',
  'com.baidu.',
  'com.netease.',
  'com.sina.',
  'com.kuaishou.',
  'com.alibaba.android.',
  'com.unionpay',
  'com.dragon.read',
  'com.xs.fm',
  'com.larus.nova',
  'com.lemon.lv',
  'com.eg.android.AlipayGphone',
  'com.alibaba.wireless',
  'com.cainiao.wireless',
  'me.ele',
  'com.youku.phone',
  'com.autonavi.minimap',
  'com.xunmeng.pinduoduo',
  'com.dianping.v1',
  'com.zhihu.android',
  'com.xingin.xhs',
  'com.smile.gifmaker',
  'tv.danmaku.bili',
  'com.kugou.android',
  'cn.kuwo.player',
  'com.qiyi.video',
  'com.hunantv.imgo.activity',
  'com.sdu.didi.psnger',
  'com.MobileTicket',
  'ctrip.android.view',
  'com.Qunar',
  'com.wuba',
  'com.douban.frodo',
  'com.greenpoint.android.mc10086.activity',
  'com.sinovatech.unicom.ui',
  'com.ct.client',
  'com.chinamworld.main',
  'com.icbc',
  'cmb.pb',
  'com.android.bankabc',
  'com.iflytek.inputmethod',
  'com.sohu.inputmethod.sogou',
];

/// 同一家的海外应用, 以及会用来打开国外网站的浏览器.
const _needsProxy = {
  'com.ss.android.ugc.trill',
  'com.tencent.ig',
  'com.tencent.iglite',
  'com.tencent.mtt',
};

bool isDomesticApp(String package) =>
    !_needsProxy.contains(package) &&
    !package.contains('browser') &&
    _domestic.any(
      (name) => name.endsWith('.') ? package.startsWith(name) : package == name,
    );
