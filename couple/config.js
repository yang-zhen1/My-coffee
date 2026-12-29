// 情侣小窝后端配置
// 注册 Supabase 后，把 Project URL 和 anon public key 填到下面两行。
// anon key 是公开密钥，可以放在前端；但绝不要填 service_role key，那是最高权限密钥。
// 两项都为空时，页面自动进入本地演示模式（数据只存在自己手机里，两个人不会同步）。
window.COUPLE_CONFIG = {
  supabaseUrl: "",
  supabaseAnonKey: ""
};
