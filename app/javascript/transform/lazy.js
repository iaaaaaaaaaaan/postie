// Code on a large event, which only the process of a transform runs, see Transform::Lazy. The event is objects that ask
// postie for one level of an object, one page of a list, or one long text, when code first reads it, so what code never
// reads never takes memory here. The body that code sends to a kind that takes it uncut keeps each part that code did not
// change, and each long text of the event, as a reference that postie writes out.
(function (root) {
  "use strict"

  const PAGE = 1024 // items of a list, as Transform::Lazy#page gives them
  const { deliver } = root.PostieEdges

  root.postieRunLazy = function (kind, transform, nonce, people, lined, mark) {
    const level = root.postieLevel, page = root.postiePage, longText = root.postieText
    delete root.postieLevel // code reads the event through the objects, never by these
    delete root.postiePage
    delete root.postieText
    const metas = new WeakMap()
    const texts = [] // [ id, text ] of each long text that code read

    // A part that code changed.
    const touch = (meta) => {
      for (let m = meta; m && !m.touched; m = m.parent) m.touched = true
    }

    const value = (v, stub, parent) => (stub && stub[1] !== "s" ? node(stub[0], stub[1], stub[2], parent) : v)

    // Whether code left a part as it came, the parts in it too. A small object in it is a plain one, which code can change
    // unseen, so it has to write the JSON that postie gives for it again. Asked only once code is done.
    const unchanged = (meta) => {
      if (meta.same === undefined) meta.same = !meta.touched && meta.kids.every(unchanged) && meta.loaded.every(same)
      return meta.same
    }
    const same = ([ ask, now ]) => JSON.parse(ask()).values.every((v, i) => {
      const [ was, is ] = now(v, i)
      return was === null || typeof was !== "object" || JSON.stringify(is) === JSON.stringify(was)
    })

    // { values, stubs: { index: [ id, "a", "o" or "s", length ] } } from postie.
    const entries = (json) => {
      const { values, stubs } = JSON.parse(json)
      return values.map((v, i) => [ v, stubs[i] ])
    }

    // An assignment would set the prototype for the key __proto__, which JSON.parse makes a key like any other.
    const own = (target, key, v) => (key === "__proto__" ? Reflect.defineProperty(target, key, { value: v, writable: true, enumerable: true, configurable: true }) : (target[key] = v))

    function node(id, kind, length, parent) {
      const meta = { id, parent, touched: false, kids: [], loaded: [] }
      if (parent) parent.kids.push(meta)
      const list = kind === "a"
      const target = list ? [] : {}
      if (list) target.length = length
      const pages = new Set()
      const pending = new Map() // key => id of a long text, which comes when code reads it
      let whole = false

      const put = (key, v, stub) => {
        if (stub && stub[1] === "s") pending.set(String(key), stub[0])
        own(target, key, value(v, stub, meta))
      }
      // A text whose place code cut off with the length of a list never comes, as that passes no trap.
      const fill = (key) => {
        const id = pending.get(key)
        if (id === undefined) return
        pending.delete(key)
        if (!Object.hasOwn(target, key)) return
        const text = longText(id)
        texts.push([ id, text ])
        own(target, key, text)
      }

      const load = (p) => {
        if (pages.has(p)) return
        pages.add(p)
        whole = pages.size * PAGE >= length
        meta.loaded.push([ () => page(id, p * PAGE, PAGE), (v, i) => [ v, target[p * PAGE + i] ] ])
        entries(page(id, p * PAGE, PAGE)).forEach(([ v, stub ], i) => put(p * PAGE + i, v, stub))
      }
      const all = () => {
        if (whole) return
        if (list) for (let p = 0; p * PAGE < length; p++) load(p)
        else {
          meta.loaded.push([ () => level(id), ([ key, v ]) => [ v, target[key] ] ])
          for (const [ [ key, v ], stub ] of entries(level(id))) put(key, v, stub)
        }
        whole = true
      }
      // Each read of code comes here, so it stays short. A key that is no index, such as 1.0, loads a page for nothing.
      const read = (key) => {
        if (whole) return
        if (!list) return all()
        const i = typeof key === "string" ? Number(key) : NaN
        if (i >= 0 && i < length) load(Math.floor(i / PAGE))
      }
      const change = () => { all(); touch(meta) }

      // A long text that code replaces or deletes never comes. One that keeps its place, as Object.freeze leaves it, comes
      // first, since it could not come once its place is read-only.
      const proxy = new Proxy(target, {
        get(t, key, receiver) { read(key); fill(key); return Reflect.get(t, key, receiver) },
        has(t, key) { read(key); return Reflect.has(t, key) },
        ownKeys(t) { all(); return Reflect.ownKeys(t) },
        getOwnPropertyDescriptor(t, key) { read(key); fill(key); return Reflect.getOwnPropertyDescriptor(t, key) },
        set(t, key, v, receiver) { change(); if (receiver === proxy) pending.delete(key); return Reflect.set(t, key, v, receiver) },
        deleteProperty(t, key) { change(); pending.delete(key); return Reflect.deleteProperty(t, key) },
        defineProperty(t, key, descriptor) {
          change()
          if ("value" in descriptor || "get" in descriptor || "set" in descriptor) pending.delete(key)
          else fill(key)
          return Reflect.defineProperty(t, key, descriptor)
        },
        setPrototypeOf(t, prototype) { change(); return Reflect.setPrototypeOf(t, prototype) },
        preventExtensions(t) { change(); return Reflect.preventExtensions(t) }
      })
      metas.set(proxy, meta)
      return proxy
    }

    // As JSON.stringify writes the output, with references in its body. Its first call is for the output itself.
    const references = () => {
      const held = new WeakSet()
      let output
      return function (key, v) {
        if (output === undefined) return (output = v)
        if (!(this === output && key === "body") && !held.has(this)) return v
        const meta = v !== null && typeof v === "object" ? metas.get(v) : undefined
        if (meta && unchanged(meta)) return { [mark]: meta.id }
        // A text that is one of the event goes as a reference too, unless it is only spaces, which the body cannot be.
        const known = typeof v === "string" ? texts.find(([ , text ]) => text.length === v.length && text === v) : undefined
        if (known && /\S/.test(v)) return { [mark]: known[0] }
        if (v !== null && typeof v === "object") held.add(v)
        return v
      }
    }

    const result = deliver(kind, JSON.parse(transform), node(0, "o", 0, null), nonce, { people: JSON.parse(people), replacer: mark ? references() : undefined })
    const { status, payload, message, logs, thread, shown, cut, missing } = result
    const line = lined && status === "send" ? root.PostieEdges.line(kind, result) : undefined
    const reason = status === "skip" ? root.PostieCore.whyNothing(null, result, true) : undefined
    return JSON.stringify({ status, payload, message, logs, thread, shown, cut, missing, line, reason })
  }
})(globalThis)
