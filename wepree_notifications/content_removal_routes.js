'use strict';

const ROOTS = new Set(['posts','loops','quotes']);
const KINDS = {posts:'image', loops:'loop', quotes:'quote'};
const idOK = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,200}$/.test(value);
const AUDIT = 'moderationContentRemovals';

function parseTarget(value) {
  const { collection, id, commentId, replyId } = value || {};
  if (!ROOTS.has(collection) || !idOK(id)) return null;
  if (commentId != null && !idOK(commentId)) return null;
  if (replyId != null && (!commentId || !idOK(replyId))) return null;
  const path = [collection,id];
  if (commentId) path.push('comments',commentId);
  if (replyId) path.push('replies',replyId);
  return {collection,id,commentId:commentId || null,replyId:replyId || null,
    kind:replyId ? 'reply' : commentId ? 'comment' : KINDS[collection],path:path.join('/')};
}

// Use the same nested structure for the audit so Firestore rules can guard
// every previously removed ID without hashes or delimiter ambiguities.
function targetRefs(db, target) {
  const root = db.collection(target.collection).doc(target.id);
  const rootAudit = db.collection(AUDIT).doc(target.collection+'_'+target.id);
  const docs = [root], audits = [rootAudit];
  if (target.commentId) {
    docs.push(root.collection('comments').doc(target.commentId));
    audits.push(rootAudit.collection('comments').doc(target.commentId));
  }
  if (target.replyId) {
    docs.push(docs[1].collection('replies').doc(target.replyId));
    audits.push(audits[1].collection('replies').doc(target.replyId));
  }
  return {root,docs,audits,doc:docs[docs.length-1],audit:audits[audits.length-1]};
}

// No unrestricted arbitrary path or visibility override for unreported
// content. A validated report is the only route to nonpublic content.
async function publiclyModeratable(db, reader, data) {
  if (!data || data.deleted === true || data.hidden === true ||
      data.isPrivate === true || data.visibility === 'private') return false;
  const type = String(data.groupType || '').toLowerCase();
  if (type && type !== 'public') return false;
  if (!data.groupId) return true;
  if (!idOK(data.groupId)) return false;
  const group = await reader(db.collection('groups').doc(data.groupId));
  return group.exists && group.get('deleting') !== true &&
    String(group.get('type') || group.get('groupType') || '').toLowerCase() === 'public';
}

async function removalState(db, rawTarget) {
  const target = parseTarget(rawTarget);
  if (!target) return {state:'unsupported'};
  const refs = targetRefs(db,target);
  const audits = await Promise.all(refs.audits.map(ref => ref.get()));
  const first = audits.findIndex(s => s.exists);
  if (first !== -1) return {
    state:'removed', cleanupPending: first === audits.length-1 &&
      audits[first].get('cleanupState') !== 'complete',
    removedAt:audits[first].get('removedAt')?.toMillis?.() || 0,
  };
  const docs = await Promise.all(refs.docs.map(ref => ref.get()));
  return {state:docs.every(d=>d.exists) ? 'available' : 'unavailable'};
}

async function cleanupDescendants(db, refs, stamp) {
  try {
    // The visible document was deleted transactionally. Clean its child
    // collections separately; never issue a second delete of the parent.
    // The rule patch prevents clients recreating the removed path.
    const current = await refs.doc.get();
    if (current.exists) return false;
    for (const collection of await refs.doc.listCollections()) {
      await db.recursiveDelete(collection);
    }
    await refs.audit.update({cleanupState:'complete',cleanupAt:stamp()});
    return true;
  } catch (error) {
    console.error('Moderation descendant cleanup:',error.message);
    // Retain the private pending audit, allowing an authenticated retry.
    return false;
  }
}

function registerContentRemovalRoutes({app,db,admin,featureAuth,featureAdmin}) {
  const reports = db.collection('moderationReports');
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();

  app.post('/developer/remove-content',featureAuth,featureAdmin,async (req,res) => {
    try {
      const body = req.body || {};
      const {reportId, reason, confirmed} = body;
      if (confirmed !== true || typeof reason !== 'string' ||
          !reason.trim() || reason.trim().length > 500 ||
          (reportId != null && !idOK(reportId))) {
        return res.status(400).json({error:'Confirm removal and enter a reason (1–500 characters).'});
      }
      // A caller selects either a report or an ordinary root document.
      if (reportId != null && (body.collection != null || body.id != null ||
          body.commentId != null || body.replyId != null)) {
        return res.status(400).json({error:'Choose either a report or a content item.'});
      }
      const direct = reportId == null ? parseTarget(body) : null;
      if (reportId == null && (!direct || direct.commentId)) {
        return res.status(400).json({error:'Only images, loops and quotes can be removed directly.'});
      }
      const result = await db.runTransaction(async tx => {
        const reportRef = reportId == null ? null : reports.doc(reportId);
        let target = direct;
        if (reportRef) {
          const report = await tx.get(reportRef);
          if (!report.exists) return {code:404,error:'Report not found.'};
          target = parseTarget(report.get('target'));
          if (!target) return {code:400,error:'This report is not a removable content item.'};
        }
        const refs = targetRefs(db,target);
        const audits = [];
        for (const ref of refs.audits) audits.push(await tx.get(ref));
        const prior = audits.findIndex(s=>s.exists);
        if (prior !== -1) {
          // Exact repeat is idempotent. For ancestor removals, prevent a
          // second count mutation or deletion of a child of deleted content.
          if (reportRef) tx.update(reportRef,{status:'reviewed',reviewedBy:req.featureUid,updatedAt:stamp()});
          return {target,refs,already:true,
            cleanup:prior===audits.length-1 && audits[prior].get('cleanupState') !== 'complete'};
        }
        const docs = [];
        for (const ref of refs.docs) docs.push(await tx.get(ref));
        if (docs.some(s=>!s.exists)) return {code:404,error:'This content is already unavailable.'};

        if (!reportRef && !(await publiclyModeratable(db,ref=>tx.get(ref),docs[0].data()))) {
          return {code:403,error:'Nonpublic content can only be removed from a valid report.'};
        }

        let count = 1;
        if (target.commentId && !target.replyId) {
          // commentCount in We Pree includes both comments and replies.
          // Read all direct replies before deleting the comment; subsequent
          // recursive cleanup is separately retryable.
          const replies = await tx.get(refs.doc.collection('replies'));
          count += replies.size;
        }
        const rootCount = docs[0].get('commentCount');
        tx.set(refs.audit, {
          target,reason:reason.trim(),removedBy:req.featureUid,
          source:reportRef ? 'report' : 'content-manager',
          reportId:reportId || null,removedAt:stamp(),cleanupState:'pending',
        });
        tx.delete(refs.doc);
        if (!target.commentId) {
          tx.delete(db.collection('featuredContent').doc(target.collection+'_'+target.id));
        } else if (typeof rootCount === 'number' && Number.isFinite(rootCount)) {
          tx.update(refs.root,{commentCount:Math.max(0,rootCount-count)});
        }
        if (reportRef) tx.update(reportRef,{status:'reviewed',reviewedBy:req.featureUid,updatedAt:stamp()});
        return {target,refs,already:false,cleanup:true};
      });
      if (result.error) return res.status(result.code).json({error:result.error});
      const complete = result.cleanup ? await cleanupDescendants(db,result.refs,stamp) : true;
      return res.set('Cache-Control','no-store').json({
        ok:true,target:result.target,alreadyRemoved:result.already,
        cleanupPending:!complete,
      });
    } catch (error) {
      console.error('Developer content removal:',error.message);
      return res.status(500).json({error:'Removal could not be confirmed. Refresh or retry the same item.'});
    }
  });
}

module.exports = {registerContentRemovalRoutes,parseTarget,targetRefs,removalState,publiclyModeratable};
