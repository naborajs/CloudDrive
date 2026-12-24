export const Platform = {
  OS: 'android',
  select: <T>(opts: { ios?: T; android?: T; default?: T }): T | undefined => opts.android ?? opts.default,
};
