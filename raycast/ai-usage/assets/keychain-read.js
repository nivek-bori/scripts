ObjC.import('Foundation');
ObjC.import('Security');
ObjC.import('LocalAuthentication');
function run(argv) {
  const context = $.LAContext.alloc.init;
  const manual = argv[1] === 'manual';
  context.interactionNotAllowed = !manual;
  const query = $({class: 'genp', svce: argv[0], r_Data: true, m_Limit: 'm_LimitOne', u_AuthUI: manual ? 'u_AuthUIA' : 'u_AuthUIF'}).mutableCopy;
  query.setObjectForKey(context, $('u_AuthContext'));
  const result = Ref();
  const status = $.SecItemCopyMatching(query, result);
  if (status !== 0) return JSON.stringify({status: Number(status)});
  const data = ObjC.castRefToObject(result[0]);
  const value = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  return JSON.stringify({status: 0, value: ObjC.unwrap(value)});
}
