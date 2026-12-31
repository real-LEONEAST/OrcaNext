import assert from 'node:assert/strict';
import ts from 'typescript';

const K = ts.SyntaxKind;
const controlHeads = new Set([K.IfKeyword, K.WhileKeyword, K.ForKeyword, K.WithKeyword]);
const expressionEnds = new Set([
  K.Identifier, K.StringLiteral, K.NumericLiteral, K.BigIntLiteral, K.RegularExpressionLiteral,
  K.NoSubstitutionTemplateLiteral, K.TemplateTail, K.ThisKeyword, K.TrueKeyword, K.FalseKeyword,
  K.NullKeyword, K.PlusPlusToken, K.MinusMinusToken, K.CloseParenToken, K.CloseBracketToken, K.CloseBraceToken
]);

export function tokenize(text) {
  const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, text);
  const tokens = [];
  const templates = [];
  const parens = [];
  let previous;
  let canDivide = false;
  let depth = 0;
  for (let kind = scanner.scan(); kind !== K.EndOfFileToken; kind = scanner.scan()) {
    // Roll back an unterminated regex so a division cannot swallow the rest of the line.
    if ((kind === K.SlashToken || kind === K.SlashEqualsToken) && !canDivide) {
      kind = scanner.tryScan(() => {
        const regex = scanner.reScanSlashToken();
        return !scanner.isUnterminated() && regex;
      }) || kind;
    }
    // Hide interpolations too. Only the brace at the template's own depth resumes literal text.
    if (kind === K.TemplateHead) templates.push(depth);
    if (kind === K.OpenBraceToken) depth++;
    if (kind === K.CloseBraceToken) {
      if (templates.at(-1) === depth) {
        kind = scanner.reScanTemplateToken(false);
        if (kind === K.TemplateTail) templates.pop();
      } else {
        depth--;
      }
    }
    // A statement (including a regex) can follow if (...), unlike a function call.
    if (kind === K.OpenParenToken) parens.push(previous);
    const afterControl = kind === K.CloseParenToken && controlHeads.has(parens.pop());
    const memberOrType = previous === K.DotToken || previous === K.QuestionDotToken || previous === K.AsKeyword;
    canDivide = !afterControl && (expressionEnds.has(kind) || memberOrType);
    previous = kind;
    if (!templates.length) tokens.push({ text: scanner.getTokenText(), pos: scanner.getTokenStart() });
  }
  return tokens;
}

const closers = new Map([['(', ')'], ['{', '}'], ['[', ']']]);

export function afterGroup(tokens, start, location) {
  const stack = [];
  for (let i = start; i < tokens.length; i++) {
    const { text } = tokens[i];
    if (closers.has(text)) {
      stack.push(closers.get(text));
    } else if (text === ')' || text === '}' || text === ']') {
      assert.equal(text, stack.pop(), location + ': mismatched delimiter');
      if (!stack.length) return i + 1;
    }
  }
  assert.fail(location + ': unclosed ' + tokens[start].text);
}
