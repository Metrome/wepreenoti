// Run from GitHub Actions every 10 minutes; requires FIREBASE_SERVICE_ACCOUNT.
// The charts scan is an approximation of ChartsPage because the UI looks at
// 300 newest documents/collection. Increase CHART_SCAN_LIMIT to 300 for parity,
// but doing so can exceed Firebase Spark's daily read quota.
'use strict';
const admin = require('firebase-admin');
const key = process.env.FIREBASE_SERVICE_ACCOUNT;
if (!key) throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
if (!admin.apps.length) admin.initializeApp({credential: admin.credential.cert(JSON.parse(key))});
const db = admin.firestore(), messaging = admin.messaging();
const now = Date.now(), TS = admin.firestore.Timestamp;
const CHART_SCAN_LIMIT = Math.min(Math.max(Number(process.env.CHART_SCAN_LIMIT || 60), 10), 300);
const MS = { minute: 60000, hour: 3600000, day: 86400000 };
const tsMillis = v => v && typeof v.toMillis === 'function' ? v.toMillis() : 0;
const nonblank = v => String(v || '').trim();
const unique = arr => [...new Set(arr.filter(Boolean).map(String))];

async function sendToUser(uid, title, body, data = {}) {
  const tokensSnap = await db.collection('users').doc(uid).collection('tokens').get();
  const tokenDocs = tokensSnap.docs.filter(d => d.id || d.data().token);
  const entries = tokenDocs.map(doc => ({ref:doc.ref, token:nonblank(doc.data().token || doc.id)})).filter(e => e.token);
  if (!entries.length) return {sent:0,failed:0};
  let sent = 0, failed = 0;
  for (let i=0; i<entries.length; i+=500) {
    const batch = entries.slice(i,i+500);
    const response = await messaging.sendEachForMulticast({
      tokens:batch.map(t=>t.token),
      notification:{title,body},
      data:Object.fromEntries(Object.entries(data).map(([k,v])=>[k,String(v)])),
      android:{priority:'high'},
      apns:{payload:{aps:{sound:'default'}}}
    });
    sent += response.successCount; failed += response.failureCount;
    await Promise.all(response.responses.map((r,j)=>{
      const code = r.error?.code;
      if (code === 'messaging/registration-token-not-registered' || code === 'messaging/invalid-registration-token') {
        return batch[j].ref.delete().catch(()=>{});
      }
      if (r.error) console.warn('FCM error for recipient',uid,code);
      return Promise.resolve();
    }));
  }
  return {sent,failed};
}

// A single push per user per six hours, aggregating unread conversations.
// A message must have remained unread for at least 30 minutes.
async function unreadReminders() {
  const rooms = new Map();
  for (const [kind, collection] of [['private','chats'],['group','groups']]) {
    const snap = await db.collection(collection).get();
    for (const room of snap.docs) {
      const d = room.data(), participants = kind === 'private'
        ? unique(d.users || [])
        : unique([...(d.members || []), d.adminId, d.admin, ...(d.adminIds || []), ...(d.admins || [])]);
      if (!participants.length) continue;
      const recent = await room.ref.collection('messages').orderBy('timestamp','desc').limit(1).get();
      if (recent.empty) continue;
      const m = recent.docs[0].data();
      const at = tsMillis(m.timestamp);
      if (!at || at > now - 30*MS.minute || at < now-7*MS.day) continue;
      for (const uid of participants) {
        if (uid === nonblank(m.senderId)) continue;
        if (Array.isArray(m.hiddenBy) && m.hiddenBy.includes(uid)) continue;
        if (!rooms.has(uid)) rooms.set(uid, []);
        rooms.get(uid).push({kind, roomId:room.id, timestamp:at, name:nonblank(d.groupName || 'your group')});
      }
    }
  }
  let attempted = 0;
  for (const [uid, candidates] of rooms) {
    let count = 0;
    for (const r of candidates) {
      const receipt = await db.collection('users').doc(uid).collection('chatReadReceipts').doc(`${r.kind}_${r.roomId}`).get();
      if (tsMillis(receipt.data()?.lastReadAt) < r.timestamp) count++;
    }
    if (!count) continue;
    const user = await db.collection('users').doc(uid).get();
    if (!user.exists || user.data()?.unreadRemindersEnabled === false) continue;
    const tokenCheck = await db.collection('users').doc(uid).collection('tokens').limit(1).get();
    if (tokenCheck.empty) continue;
    const marker = db.collection('scheduledNotificationStates').doc(`unread_${uid}`);
    const claimed = await db.runTransaction(async tx => {
      const previous = await tx.get(marker);
      if (now-tsMillis(previous.data()?.lastSentAt) < 6*MS.hour) return false;
      tx.set(marker,{lastSentAt:TS.fromMillis(now),unreadConversations:count},{merge:true});
      return true;
    });
    if (!claimed) continue;
    const title = 'Unread messages on We Pree';
    const body = count === 1 ? 'You have a conversation with unread messages.' : `You have unread messages in ${count} conversations.`;
    await db.collection('users').doc(uid).collection('notifications').add({type:'unread_reminder',message:body,notificationText:body,timestamp:TS.now(),isRead:false});
    try { await sendToUser(uid,title,body,{type:'unread_reminder',source:'notification_panel'}); }
    catch(e) { console.warn('Unread push error',uid,e.message); }
    attempted++;
  }
  return attempted;
}

function score(doc) {
  const d=doc.data(), age=(now-tsMillis(d.timestamp))/MS.hour;
  if (age<0 || age>168) return 0;
  const likes=Array.isArray(d.likes)?d.likes.length:Math.max(0,Number(d.likesCount || d.likeCount || 0));
  const comments=Math.max(0,Number(d.commentCount || d.commentsCount || 0));
  return (likes+3*comments)*Math.pow(0.5,age/48);
}
function topFive(docs) {
  return docs.map(doc=>({doc,score:score(doc)})).filter(x=>x.score>0)
    .sort((a,b)=>b.score-a.score || tsMillis(b.doc.data().timestamp)-tsMillis(a.doc.data().timestamp) || a.doc.ref.path.localeCompare(b.doc.ref.path))
    .slice(0,5);
}
async function chartsAlerts() {
  const buckets={};
  for(const col of ['posts','loops','quotes']) {
    const snap=await db.collection(col).orderBy('timestamp','desc').limit(CHART_SCAN_LIMIT).get();
    buckets[col]=snap.docs;
  }
  const candidates=[...topFive([...buckets.posts,...buckets.loops,...buckets.quotes]),...Object.values(buckets).flatMap(topFive)];
  const active = new Map(candidates.map(x=>[x.doc.ref.path,x.doc]));
  // Track qualification only for posts the scanner can see. A previously
  // trending post that drops out is reset on the next run.
  const stateCollection=db.collection('chartQualificationStates');
  const stateSnap=await stateCollection.get();
  const existing=new Map(stateSnap.docs.map(d=>[d.id,d]));
  for(const state of stateSnap.docs) {
    if (state.data().active === true && !active.has(nonblank(state.data().postPath))) {
      await state.ref.update({active:false,firstSeenAt:admin.firestore.FieldValue.delete()});
    }
  }
  let alerted=0;
  for(const [path,doc] of active) {
    const id=Buffer.from(path).toString('hex');
    const stateRef=stateCollection.doc(id);
    const current=existing.get(id)?.data();
    const firstSeen=tsMillis(current?.firstSeenAt);
    if (!current?.active || !firstSeen) {
      await stateRef.set({postPath:path,active:true,firstSeenAt:TS.fromMillis(now),notified:current?.notified===true},{merge:true});
      continue;
    }
    if (now-firstSeen < 10*MS.minute || current.notified === true) continue;
    const owner=nonblank(doc.data().userId);
    if (!owner) continue;
    const u=await db.collection('users').doc(owner).get();
    if (!u.exists || u.data()?.chartNotificationsEnabled===false) continue;
    const claimed=await db.runTransaction(async tx=>{
      const state=await tx.get(stateRef);
      const d=state.data();
      if(!d?.active || d.notified===true || now-tsMillis(d.firstSeenAt)<10*MS.minute) return false;
      tx.update(stateRef,{notified:true,notifiedAt:TS.fromMillis(now)});
      return true;
    });
    if (!claimed) continue;
    const collection=doc.ref.parent.id;
    const title='Your post made the Charts!';
    const body=`Your ${collection==='loops'?'loop':collection==='quotes'?'quote':'post'} has stayed on the We Pree Charts for at least 10 minutes.`;
    await db.collection('users').doc(owner).collection('notifications').add({type:'chart_milestone',message:body,notificationText:body,postId:doc.id,collection,timestamp:TS.now(),isRead:false});
    try {await sendToUser(owner,title,body,{type:'chart_milestone',postId:doc.id,collection,source:'notification_panel'});}
    catch(e) {console.warn('Chart push error',path,e.message);}
    alerted++;
  }
  return alerted;
}
(async()=>{
  console.log('Scheduled We Pree notifications',new Date(now).toISOString());
  console.log('Unread reminders attempted:',await unreadReminders());
  console.log('Charts milestones:',await chartsAlerts());
})().catch(err=>{console.error(err);process.exitCode=1;});
