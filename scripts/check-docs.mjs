import assert from 'node:assert/strict'
import { readFile, readdir, stat } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import MarkdownIt from 'markdown-it'

const root = fileURLToPath(new URL('../', import.meta.url))
const docs = path.join(root, 'docs')
const markdown = new MarkdownIt({ html: true })
const required = [
  'README.md', 'docs/index.md', 'docs/contributing.md',
  ...['getting-started', 'nodes', 'ipv6-nat', 'forwarding', 'tls', 'maintenance', 'troubleshooting']
    .map((name) => `docs/guide/${name}.md`)
]

async function pages(directory) {
  const result = []
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue
    const filename = path.join(directory, entry.name)
    if (entry.isDirectory()) result.push(...await pages(filename))
    else if (entry.name.endsWith('.md')) result.push(filename)
  }
  return result
}

for (const name of required) assert((await stat(path.join(root, name))).isFile(), `Missing ${name}`)
const files = [path.join(root, 'README.md'), ...await pages(docs)]
let links = 0
const errors = []
for (const file of files) {
  const html = markdown.render(await readFile(file, 'utf8'))
  for (const [, value] of html.matchAll(/(?:href|src)="([^"]+)"/g)) {
    // Network URLs and page-local anchors do not address source files.
    if (/^(?:[a-z][a-z\d+.-]*:|\/\/|#)/i.test(value)) continue
    links++
    let target
    try {
      const pathname = decodeURIComponent(value.split(/[?#]/)[0])
      const base = file.startsWith(docs + path.sep) ? docs : root
      target = pathname.startsWith('/')
        ? path.join(base, pathname.slice(1))
        : path.resolve(path.dirname(file), pathname)
      const relative = path.relative(root, target)
      assert(!relative.startsWith('..') && !path.isAbsolute(relative), 'Link escapes repository')
      const candidates = path.extname(target) ? [target] : [target + '.md', path.join(target, 'index.md'), target]
      let exists = false
      for (const candidate of candidates) {
        try { if ((await stat(candidate)).isFile()) { exists = true; break } }
        catch (error) { if (error.code !== 'ENOENT' && error.code !== 'ENOTDIR') throw error }
      }
      assert(exists, `Missing local target: ${value}`)
    } catch (error) {
      errors.push(`${path.relative(root, file)}: ${value}: ${error.message}`)
    }
  }
}
assert.equal(errors.length, 0, errors.join('\n'))
console.log(`Documentation check passed: ${files.length} pages, ${links} local links.`)
