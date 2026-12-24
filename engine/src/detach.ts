/**
 * Take a node out of the page without breaking the page's own code.
 *
 * Instagram, TikTok and Facebook draw with React, which keeps a reference to every node it drew. When React
 * later removes or replaces a node NoScroll already took out, or inserts a new one before it, the DOM throws NotFoundError
 * and React drops the whole screen: the feed goes blank or starts glitching. So an empty comment stays where
 * the node was, and removeChild, insertBefore and replaceChild use the comment in the node's place. Nothing changes until
 * NoScroll removes its first node, so a sign-in page is never touched.
 *
 * A box can be taken out before it is full: a feed list that so far holds only the row of Reels looks like
 * the row. The page still has that box and puts the posts in it, so a removed box is watched, and it goes
 * back to its place as soon as it holds a post.
 */

const marks = new WeakMap<Node, Comment>();
let boxWatcher: MutationObserver | null = null;
let patched = false;

/** The comment that stands in `parent` for a node NoScroll removed from it, or null. */
function markIn(parent: Node, node: Node | null): Comment | null {
  if (!node || node.parentNode === parent) return null;
  const mark = marks.get(node);
  return mark && mark.parentNode === parent ? mark : null;
}

function patchNodeMethods(): void {
  if (patched) return;
  patched = true;
  const removeChild = Node.prototype.removeChild;
  const insertBefore = Node.prototype.insertBefore;
  const replaceChild = Node.prototype.replaceChild;

  Node.prototype.removeChild = function <T extends Node>(this: Node, child: T): T {
    const mark = markIn(this, child);
    if (!mark) return removeChild.call(this, child) as T;
    removeChild.call(this, mark);
    marks.delete(child);
    return child;
  };

  Node.prototype.insertBefore = function <T extends Node>(this: Node, node: T, before: Node | null): T {
    return insertBefore.call(this, node, markIn(this, before) ?? before) as T;
  };

  Node.prototype.replaceChild = function <T extends Node>(this: Node, node: Node, child: T): T {
    const mark = markIn(this, child);
    if (!mark) return replaceChild.call(this, node, child) as T;
    replaceChild.call(this, node, mark);
    marks.delete(child);
    return child;
  };
}

/** `changed` is a node in a removed box. */
function putBackIfItHoldsPosts(changed: Node): void {
  let node = changed;
  while (node.parentNode) node = node.parentNode;
  const mark = marks.get(node);
  if (!mark?.parentNode || !(node as Element).querySelector('article')) return;
  mark.parentNode.replaceChild(node, mark);
  marks.delete(node);
}

export function stopWatchingBoxes(): void {
  boxWatcher?.disconnect();
  boxWatcher = null;
}

/** `box`: a rule chose this node by what was inside it, so what the page puts in it later counts. */
export function detach(node: Element, box = false): void {
  const parent = node.parentNode;
  if (!parent) return;
  patchNodeMethods();
  // The page put a removed node back and it goes again: its old comment goes too.
  marks.get(node)?.remove();
  const mark = document.createComment('');
  parent.replaceChild(mark, node);
  marks.set(node, mark);
  if (!box) return;
  boxWatcher ??= new MutationObserver((records) => {
    for (const r of records) putBackIfItHoldsPosts(r.target);
  });
  boxWatcher.observe(node, { childList: true, subtree: true });
}
