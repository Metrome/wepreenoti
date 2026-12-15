'use strict';

const crypto = require('crypto');
const {removalState} = require('./content_removal_routes');
const CONTENT = new Set(['posts', 'loops', 'quotes']);
const ROOTS = new Set([...CONTENT, 'groups', 'users']);
const REASONS = new Set(['harassment', 'nudity', 'spam', 'threat', 'misinformation']);
const STATUSES = new Set(['pending', 'reviewed', 'dismissed']);
const idOK = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,200}$/.test(value);
const clean = (value, max = 1600) => typeof value === 'string' ? value.trim().slice(0, max) : '';
const pick = (...values) => values.find(v => typeof v === 'string' && v.trim()) || '';
const digest = value => crypto.createHash('sha256').update(JSON.stringify(value)).digest('hex');

function parseReport(body) {
  const {collection, id, commentId, replyId, reason} = body || {};
  if (!ROOTS.has(collection) || !idOK(id) || !REASONS.has(reason)) return null;
  if (commentId != null && (!CONTENT.has(collection) || !idOK(commentId))) return null;
  if (replyId != null && (!commentId || !idOK(replyId))) return null;
  const path = [collection, id];
  if (commentId) path.push('comments', commentId);
  if (replyId) path.push('replies', replyId);
  return {collection, id, commentId: commentId || null, replyId: replyId || null, reason,
    path: path.join('/'), kind: replyId ? 'reply' : commentId ? 'comment'
      : ({posts:'image', loops:'loop', quotes:'quote', groups:'group', users:'profile'})[collection]};
}

function mediaPreview(data, collection, kind) {
  if (kind === 'comment' || kind === 'reply') return [];
  const entries = [];
  const add = (raw, fallback) => {
    if (typeof raw !== 'string' || raw.length > 1800) return;
    try {
      const url = new URL(raw);
      const configured = (process.env.REPORT_MEDIA_HOSTS || '').split(',')
        .map(x => x.trim().toLowerCase()).filter(Boolean);
      const approved = new Set(['res.cloudinary.com', 'firebasestorage.googleapis.com',
        'storage.googleapis.com', ...configured]);
      if (url.protocol !== 'https:' || url.username || url.password ||
          !approved.has(url.hostname.toLowerCase())) return;
      const type = /\.(mp4|mov|webm|m4v|m3u8)$/i.test(url.pathname) ||
        url.pathname.includes('/video/upload/') ? 'video' : fallback;
      if (!entries.some(x => x.url === raw)) entries.push({url:raw,type});
    } catch (_) {}
  };
  if (collection === 'groups') add(data.groupPic, 'image');
  else if (collection === 'users') add(data.profilePic, 'image');
  else {
    add(data.imageUrl, 'image');
    add(data.videoUrl, 'video');
    if (Array.isArray(data.mediaUrls)) {
      for (const url of data.mediaUrls.slice(0, 4)) add(url, collection === 'loops' ? 'video' : 'image');
    }
  }
  return entries.slice(0,4);
}

function previewFor(data, target) {
  // Deliberately do not copy emails, phone numbers, device tokens, membership
  // lists, author UIDs, anonymous aliases, or full user/group documents.
  let title = target.kind;
  let text = '';
  if (target.kind === 'profile') {
    title = pick(data.fullName, 'User profile');
    text = clean(data.handle, 100) ? '@' + clean(data.handle, 100).replace(/^@+/, '') + '\n' : '';
    text += clean(data.bio);
  } else if (target.kind === 'group') {
    title = pick(data.groupName, 'Group');
    text = pick(data.description, data.groupDescription, data.bio);
  } else if (target.kind === 'comment' || target.kind === 'reply') {
    title = target.kind === 'reply' ? 'Comment reply' : 'Comment';
    text = pick(data.text, data.comment);
  } else {
    title = pick(data.title, data.groupName, target.kind);
    text = pick(data.text, data.caption, data.description, data.title);
  }
  return {title:clean(title, 200), text:clean(text), media:mediaPreview(data,target.collection,target.kind)};
}

function groupMember(data, uid) {
  return data.adminId === uid || data.admin === uid ||
    ['members', 'adminIds', 'admins'].some(key => Array.isArray(data[key]) && data[key].includes(uid));
}

function registerReportRoutes({app, db, admin, featureAuth, featureAdmin}) {
  const reports = db.collection('moderationReports');
  const limits = db.collection('moderationReportLimits');
  const field = admin.firestore.FieldValue;

  // Every reporter is authenticated. Only the separate developer endpoints
  // use featureAdmin's UID allowlist + passcode. No credentials enter Firestore.
  app.post('/reports', featureAuth, async (req, res) => {
    try {
      const target = parseReport(req.body);
      if (!target) return res.status(400).json({error:'Invalid report target or reason.'});
      const uid = req.featureUid;
      const rootRef = db.collection(target.collection).doc(target.id);
      const root = await rootRef.get();
      if (!root.exists) return res.status(404).json({error:'This item is no longer available.'});
      const rootData = root.data();
      // Do not let a guessed ID create reports for content in a restricted
      // group that the reporter cannot access. Group profiles themselves can
      // be reported by anyone who is signed in.
      if (CONTENT.has(target.collection)) {
        if (rootData.groupId) {
          if (!idOK(rootData.groupId)) return res.status(403).json({error:'This item is unavailable.'});
          const group = await db.collection('groups').doc(rootData.groupId).get();
          if (!group.exists) return res.status(404).json({error:'This item is no longer available.'});
          const gd = group.data();
          if (String(gd.type || gd.groupType || 'public').toLowerCase() !== 'public' && !groupMember(gd, uid)) {
            return res.status(403).json({error:'This content is not available to your account.'});
          }
        } else if ((rootData.isPrivate === true || rootData.visibility === 'private') && rootData.userId !== uid) {
          return res.status(403).json({error:'This content is not available to your account.'});
        }
      }
      let targetDoc = root;
      if (target.commentId) {
        targetDoc = await rootRef.collection('comments').doc(target.commentId).get();
        if (!targetDoc.exists) return res.status(404).json({error:'This comment is no longer available.'});
      }
      if (target.replyId) {
        targetDoc = await targetDoc.ref.collection('replies').doc(target.replyId).get();
        if (!targetDoc.exists) return res.status(404).json({error:'This reply is no longer available.'});
      }
      const preview = previewFor(targetDoc.data(), target);
      const ref = reports.doc(digest([uid, target.path, target.reason]));
      const rateRef = limits.doc(digest(uid));
      const day = new Date().toISOString().slice(0,10);
      const result = await db.runTransaction(async tx => {
        const existing = await tx.get(ref);
        if (existing.exists) return 'duplicate';
        const rate = await tx.get(rateRef);
        const count = rate.exists && rate.get('day') === day ? Number(rate.get('count') || 0) : 0;
        if (count >= 30) return 'limited';
        tx.set(rateRef, {day, count:count+1});
        tx.set(ref, {target, reporterUid:uid, preview, status:'pending',
          createdAt:field.serverTimestamp(), updatedAt:field.serverTimestamp()});
        return 'created';
      });
      res.set('Cache-Control','no-store');
      if (result === 'limited') return res.status(429).json({error:'Daily report limit reached. Try again tomorrow.'});
      return res.json({ok:true, duplicate:result === 'duplicate'});
    } catch (error) {
      console.error('Report submission:', error.message);
      return res.status(500).json({error:'Unable to submit report. Please try again.'});
    }
  });

  app.get('/developer/reports', featureAuth, featureAdmin, async (req,res) => {
    try {
      let query = reports.orderBy('createdAt','desc')
        .orderBy(admin.firestore.FieldPath.documentId(),'desc').limit(25);
      if (req.query.after != null) {
        if (!idOK(req.query.after)) return res.status(400).json({error:'Invalid page cursor.'});
        const cursor = await reports.doc(req.query.after).get();
        if (!cursor.exists) return res.status(400).json({error:'Report page changed. Refresh and try again.'});
        query = query.startAfter(cursor);
      }
      const snap = await query.get();
      // Only return moderation-specific data. Reporter identity is retained
      // server-side for duplicate prevention and rate limiting, not displayed.
      const items = await Promise.all(snap.docs.map(async doc => {
        const d = doc.data();
        const removal = await removalState(db,d.target);
        return {id:doc.id, target:d.target, preview:d.preview, status:d.status, removal,
          createdAt:d.createdAt?.toMillis?.() || 0, updatedAt:d.updatedAt?.toMillis?.() || 0};
      }));
      res.set('Cache-Control','no-store').json({items,next:snap.size===25 ? snap.docs[snap.size-1].id : null});
    } catch(error) {
      console.error('Report queue:',error.message);
      res.status(500).json({error:'Unable to load reports.'});
    }
  });

  app.post('/developer/reports', featureAuth, featureAdmin, async (req,res) => {
    try {
      const {id,status} = req.body || {};
      if (!idOK(id) || !STATUSES.has(status)) return res.status(400).json({error:'Invalid review action.'});
      const ref = reports.doc(id);
      const recorded = await db.runTransaction(async tx => {
        const snap = await tx.get(ref);
        if (!snap.exists) return false;
        tx.update(ref, {status, reviewedBy:req.featureUid, updatedAt:field.serverTimestamp()});
        return true;
      });
      if (!recorded) return res.status(404).json({error:'Report not found.'});
      res.set('Cache-Control','no-store').json({ok:true,status});
    } catch(error) {
      console.error('Report review:',error.message);
      res.status(500).json({error:'Unable to update report.'});
    }
  });
}

module.exports = {registerReportRoutes, parseReport, previewFor};
