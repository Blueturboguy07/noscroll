/**
 * Take a node out of the page without breaking the page's own code.
 *
 * Instagram, TikTok and Facebook draw with React, which keeps a reference to every node it drew. When React
 * later removes a node NoScroll already took out, or inserts a new one before it, the DOM throws NotFoundError
 * and React drops the whole screen: the feed goes blank or starts glitching. So an empty comment stays where
 * the node was, and removeChild and insertBefore use the comment in the node's place. Nothing changes until
 * NoScroll removes its first node, so a sign-in page is never touched.
 */

const marks = new WeakMap<Node, Comment>();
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
}

export function detach(node: Element): void {
  const parent = node.parentNode;
  if (!parent) return;
  patchNodeMethods();
  // The page put a removed node back and it goes again: its old comment goes too.
  marks.get(node)?.remove();
  const mark = document.createComment('');
  parent.replaceChild(mark, node);
  marks.set(node, mark);
}
