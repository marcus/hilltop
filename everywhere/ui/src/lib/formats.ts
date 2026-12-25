import type { Format } from './typing.ts'

/** What words can be made into while writing, in the order of Format.swift. The buttons and both menus read it from here. */
export const formats: { of: Format; name: string; key: string; icon: 'bold' | 'italic' | 'strike' | 'link' | 'bullets' | 'numbers' | 'quote' | 'code' | 'braces' }[] = [
  { of: 'bold', name: 'Bold', key: 'Ctrl B', icon: 'bold' }, { of: 'italic', name: 'Italic', key: 'Ctrl I', icon: 'italic' }, { of: 'strikethrough', name: 'Strikethrough', key: 'Ctrl Shift X', icon: 'strike' }, { of: 'link', name: 'Link', key: 'Ctrl K', icon: 'link' },
  { of: 'bullets', name: 'Bulleted List', key: 'Ctrl Shift 8', icon: 'bullets' }, { of: 'numbers', name: 'Numbered List', key: 'Ctrl Shift 7', icon: 'numbers' }, { of: 'quote', name: 'Quote', key: 'Ctrl Shift 9', icon: 'quote' },
  { of: 'code', name: 'Code', key: 'Ctrl Shift C', icon: 'code' }, { of: 'codeBlock', name: 'Code Block', key: 'Ctrl Alt C', icon: 'braces' },
]
