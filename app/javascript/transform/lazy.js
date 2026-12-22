// Code on a large event, which only the process of a transform runs, see Transform::Lazy. The event is objects that ask
// postie for one level of an object, or one page of a list, when code first reads it, so what code never reads never
// takes memory here. The body that code sends to a kind that takes it uncut keeps each part that code did not change,
// and did not hold as a plain object, as a reference that postie writes out.
(function (root) {
  "use strict"

  const PAGE = 1024 // items of a list, as Transform::Lazy#page gives them
  const { deliver } = root.PostieEdges

  root.postieRunLazy = function (kind, transform, nonce, people, lined, mark) {
    const level = root.postieLevel, page = root.postiePage
    delete root.postieLevel // code reads the event through the objects, never by these
    delete root.postiePage
    const metas = new WeakMap()

    // A part that code could change unseen.
    const touch = (meta) => {
      for (let m = meta; m && !m.touched; m = m.parent) m.touched = true
    }

    const value = (v, stub, parent) => {
      if (stub) return node(stub[0], stub[1], stub[2], parent)
      if (v !== null && typeof v === "object") touch(parent)
      return v
    }

    // { values, stubs: { index: [ id, "a" or "o", length ] } } from postie.
    const entries = (json) => {
      const { values, stubs } = JSON.parse(json)
      return values.map((v, i) => [ v, stubs[i] ])
    }

    // An assignment would set the prototype for the key __proto__, which JSON.parse makes a key like any other.
    const own = (target, key, v) => (key === "__proto__" ? Reflect.defineProperty(target, key, { value: v, writable: true, enumerable: true, configurable: true }) : (target[key] = v))

    function node(id, kind, length, parent) {
      const meta = { id, parent, touched: false }
      const list = kind === "a"
      const target = list ? [] : {}
      if (list) target.length = length
      const pages = new Set()
      let whole = false

      const load = (p) => {
        if (pages.has(p)) return
        pages.add(p)
        whole = pages.size * PAGE >= length
        entries(page(id, p * PAGE, PAGE)).forEach(([ v, stub ], i) => { target[p * PAGE + i] = value(v, stub, meta) })
      }
      const all = () => {
        if (whole) return
        if (list) for (let p = 0; p * PAGE < length; p++) load(p)
        else for (const [ [ key, v ], stub ] of entries(level(id))) own(target, key, value(v, stub, meta))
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

      const proxy = new Proxy(target, {
        get(t, key, receiver) { read(key); return Reflect.get(t, key, receiver) },
        has(t, key) { read(key); return Reflect.has(t, key) },
        ownKeys(t) { all(); return Reflect.ownKeys(t) },
        getOwnPropertyDescriptor(t, key) { read(key); return Reflect.getOwnPropertyDescriptor(t, key) },
        set(t, key, v, receiver) { change(); return Reflect.set(t, key, v, receiver) },
        deleteProperty(t, key) { change(); return Reflect.deleteProperty(t, key) },
        defineProperty(t, key, descriptor) { change(); return Reflect.defineProperty(t, key, descriptor) },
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
        if (meta && !meta.touched) return { [mark]: meta.id }
        if (v !== null && typeof v === "object") held.add(v)
        return v
      }
    }

    const result = deliver(kind, JSON.parse(transform), node(0, "o", 0, null), nonce, { people: JSON.parse(people), replacer: mark ? references() : undefined })
    const { status, payload, message, logs, thread, shown, missing } = result
    const line = lined && status === "send" ? root.PostieEdges.line(kind, result) : undefined
    return JSON.stringify({ status, payload, message, logs, thread, shown, missing, line })
  }
})(globalThis)
