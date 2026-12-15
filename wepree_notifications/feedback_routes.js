'use strict';

const crypto = require('crypto');
const categories = new Set(['general', 'bug', 'suggestion']);
const statusValues = new Set(['new', 'reviewed']);
const validRequestId = v => typeof v === 'string' && /^[a-f0-9]{32}$/.test(v);
const validDocId = v => typeof v === 'string' && /^[a-f0-9]{64}$/.test(v);
const hash = value => crypto.createHash('sha256').update(JSON.stringify(value)).digest('hex');
const pageSize = 25;
const dailyLimit = 10;

function parseFeedback(body) {
  const {category, message, requestId} = body || {};
  const text = typeof message === 'string' ? message.trim() : '';
  if (!categories.has(category) || !validRequestId(requestId) ||
      !text || text.length > 2000) return null;
  return {category, message:text, requestId};
}

function registerFeedbackRoutes({app, db, admin, featureAuth, featureAdmin}) {
  const feedback = db.collection('developerFeedback');
  const limits = db.collection('developerFeedbackLimits');
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();

  app.post('/feedback', featureAuth, async (req,res) => {
    try {
      const data = parseFeedback(req.body);
      if (!data) return res.status(400).json({error:'Choose a feedback type and enter a message of 1–2,000 characters.'});
      const uid = req.featureUid; // Verified Firebase token, not a client-supplied account ID.
      const ref = feedback.doc(hash([uid, data.requestId]));
      const rateRef = limits.doc(hash(uid));
      const day = new Date().toISOString().slice(0,10);
      const outcome = await db.runTransaction(async tx => {
        const old = await tx.get(ref);
        if (old.exists) {
          return old.get('message') === data.message && old.get('category') === data.category
            ? 'duplicate' : 'conflict';
        }
        const limit = await tx.get(rateRef);
        const count = limit.exists && limit.get('day') === day ? Number(limit.get('count') || 0) : 0;
        if (count >= dailyLimit) return 'limited';
        tx.set(rateRef, {day, count:count+1});
        tx.set(ref, {
          senderUid:uid, category:data.category, message:data.message,
          status:'new', createdAt:stamp(), updatedAt:stamp(),
        });
        return 'created';
      });
      res.set('Cache-Control','no-store');
      if (outcome === 'conflict') return res.status(409).json({error:'This submission ID is already used. Change the message and try again.'});
      if (outcome === 'limited') return res.status(429).json({error:'Daily feedback limit reached. Please try again tomorrow.'});
      return res.json({ok:true, duplicate:outcome === 'duplicate'});
    } catch (error) {
      console.error('Feedback submission:', error.message);
      return res.status(500).json({error:'Unable to send feedback. Please try again.'});
    }
  });

  app.get('/developer/feedback', featureAuth, featureAdmin, async (req,res) => {
    try {
      let query = feedback.orderBy('createdAt','desc')
        .orderBy(admin.firestore.FieldPath.documentId(),'desc').limit(pageSize);
      if (req.query.after != null) {
        if (!validDocId(req.query.after)) return res.status(400).json({error:'Invalid feedback page.'});
        const cursor = await feedback.doc(req.query.after).get();
        if (!cursor.exists) return res.status(400).json({error:'Feedback page changed. Refresh and try again.'});
        query = query.startAfter(cursor);
      }
      const snap = await query.get();
      const items = snap.docs.map(doc => {
        const d = doc.data();
        // Explicit allowlist: no email, phone, token, or entire user profile.
        return {id:doc.id, senderUid:d.senderUid, category:d.category,
          message:d.message, status:d.status, createdAt:d.createdAt?.toMillis?.() || 0};
      });
      return res.set('Cache-Control','no-store').json({
        items, next:snap.size === pageSize ? snap.docs[snap.size-1].id : null,
      });
    } catch (error) {
      console.error('Feedback list:',error.message);
      return res.status(500).json({error:'Unable to load feedback.'});
    }
  });

  app.post('/developer/feedback', featureAuth, featureAdmin, async (req,res) => {
    try {
      const {id,status} = req.body || {};
      if (!validDocId(id) || !statusValues.has(status))
        return res.status(400).json({error:'Invalid feedback or status.'});
      const ref = feedback.doc(id);
      const found = await db.runTransaction(async tx => {
        if (!(await tx.get(ref)).exists) return false;
        tx.update(ref,{status,updatedAt:stamp()});
        return true;
      });
      if (!found) return res.status(404).json({error:'Feedback no longer exists.'});
      return res.set('Cache-Control','no-store').json({ok:true,status});
    } catch (error) {
      console.error('Feedback status:',error.message);
      return res.status(500).json({error:'Unable to update feedback.'});
    }
  });
}

module.exports = {registerFeedbackRoutes, parseFeedback};
