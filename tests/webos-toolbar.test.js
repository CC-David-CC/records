import {afterEach, expect, test, vi} from 'vitest';
import {runInNewContext} from 'node:vm';
import entry from '../webos/index.mjs?raw';

// The assembly supplies the host modules at packaging time. Exercise the
// app's actual mount and disposal logic with only those imports substituted.
const mount = runInNewContext(entry.replace(/^import .*;$/gm, '')
  .replace('export function mount', 'function mount') + '\nmount', {
  manifest:{id:'records', name:'Records', extension:'.records'},
  AbortController, installBusinessBooks:studio => studio,

  createAppProjectStore: () => ({}),
  mountBinaryStudio: () => {
    const element = document.createElement('section');
    element.innerHTML = '<div class="binary-studio-tools"></div>';
    const tools = element.firstChild;
    for (const label of ['New','Open','Import Records backup','Open from My files','Import','Save','Save as','Download']) {
      const button = document.createElement('button');
      button.textContent = label;
      tools.append(button);
    }
    document.body.append(element);
    return {element, ready:new Promise(() => {}), dispose:vi.fn()};
  },
});

afterEach(() => document.body.replaceChildren());
const start = kind => mount({session:() => ({public:{kind}})});

test('the compact toolbar keeps file actions and includes late team tools once', () => {
  const studio = start('registered');
  const bar = studio.element.querySelector('.binary-studio-tools');
  expect([...bar.querySelectorAll('.records-primary')].map(b => b.textContent))
    .toEqual(['New','Open','Import','Save','Save as']);
  const toggle = bar.querySelector('[aria-label="More tools"]');
  expect(toggle.getAttribute('aria-expanded')).toBe('false');
  const team = document.createElement('button');
  team.textContent = 'Team projects';
  const open = vi.fn();
  team.addEventListener('click', open);
  bar.append(team);
  toggle.click();
  expect(toggle.getAttribute('aria-expanded')).toBe('true');
  team.click();
  expect(open).toHaveBeenCalledOnce();
  expect(toggle.getAttribute('aria-expanded')).toBe('false');
  expect(bar.querySelectorAll('button')).toHaveLength(10);
  studio.dispose();
});

test('Escape returns focus, disposal removes listeners and guests keep their file controls', () => {
  const studio = start('registered');
  const bar = studio.element.querySelector('.binary-studio-tools');
  const toggle = bar.querySelector('.records-more');
  // jsdom has no container layout. Simulate the visible narrow-window toggle.
  toggle.style.display = "block";
  toggle.click();
  bar.lastChild.focus();
  bar.lastChild.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true}));
  expect(document.activeElement).toBe(toggle);
  expect(toggle.getAttribute('aria-expanded')).toBe('false');
  studio.dispose();
  toggle.click();
  expect(toggle.getAttribute('aria-expanded')).toBe('false');
  const guest = start('anonymous');
  expect(guest.element.querySelector('.records-more')).toBeNull();
  guest.dispose();
});
