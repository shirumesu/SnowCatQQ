export const IMAGE_HTTP_HOST = 'https://gchat.qpic.cn';
export const IMAGE_HTTP_HOST_NT = 'https://multimedia.nt.qq.com.cn';

// 腾讯在合并转发内部统一覆盖的占位值：来源群号 / 发送者（昵称「QQ用户」）。是协议常量，不是真实账号。
export const FORWARD_PLACEHOLDER_GROUP_UIN = '284840486';
export const FORWARD_PLACEHOLDER_SENDER_UIN = '1094950020';
export const isForwardPlaceholderUin = (uin: string) =>
  uin === FORWARD_PLACEHOLDER_GROUP_UIN || uin === FORWARD_PLACEHOLDER_SENDER_UIN;
