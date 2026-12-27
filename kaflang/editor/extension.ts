// Formats files with kaf, and shows what it says is wrong with them. Colours and brackets need no code.
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import * as vscode from "vscode";

const language = "kaflang";

/** What was made for a program lies there, seen from its folder. */
const madeLibrary = ".made/library";

/** What was said about a module or a program. Mistakes can be in other files than the one that was saved. */
const said = new Map<string, vscode.DiagnosticCollection>();

/** How often each was checked, because an older check may end later. */
const rounds = new Map<string, number>();

let besideThis = "";

export function activate(context: vscode.ExtensionContext) {
  besideThis = context.asAbsolutePath("../zig-out/bin/kaf");

  const formatter = { provideDocumentFormattingEdits: format };
  context.subscriptions.push(
    vscode.languages.registerDocumentFormattingEditProvider(language, formatter),
    vscode.workspace.onDidOpenTextDocument(check),
    vscode.workspace.onDidSaveTextDocument(check),
    new vscode.Disposable(() => said.forEach(mistakes => mistakes.dispose())),
  );
  vscode.workspace.textDocuments.forEach(check);
}

/** The text may not be saved yet, so kaf formats a copy. */
async function format(document: vscode.TextDocument): Promise<vscode.TextEdit[]> {
  const folder = await mkdtemp(join(tmpdir(), "kaf-"));
  try {
    const copy = join(folder, "copy.kf");
    await writeFile(copy, document.getText());
    await kaf(document, ["format", copy]);

    const end = document.positionAt(document.getText().length);
    return [vscode.TextEdit.replace(new vscode.Range(new vscode.Position(0, 0), end), await readFile(copy, "utf8"))];
  } finally {
    await rm(folder, { recursive: true });
  }
}

async function check(document: vscode.TextDocument) {
  if (document.languageId !== language || document.uri.scheme !== "file") return;

  const { path, around } = await programOf(document);
  const round = (rounds.get(path) ?? 0) + 1;
  rounds.set(path, round);

  const words = librariesOf(document, path, around).flatMap(library => ["--library", library]);
  const output = await kaf(document, ["check", ...words, path]);
  if (rounds.get(path) === round) show(path, output);
}

interface Program {
  path: string;
  /** The program that this one lies in and works for, such as one that makes its files. It may use the folders of that one. */
  around?: string;
}

/** Those from the settings, what was made for the program, and the program around it. */
function librariesOf(document: vscode.TextDocument, path: string, around?: string): string[] {
  const known = settings(document).get<string[]>("libraries", []);
  const made = join(around ?? path, madeLibrary);
  return [...known.map(library => resolve(folderOf(document), library)), ...(existsSync(made) ? [made] : []), ...(around ? [around] : [])];
}

/** The whole program that a file belongs to, because a folder alone does not know the others beside it. */
async function programOf(document: vscode.TextDocument): Promise<Program> {
  const file = document.fileName;
  const folders = foldersAround(document);

  let path = folders[0];
  for (const folder of folders) {
    const texts = await textsIn(folder);
    if (texts.length === 0 && !existsSync(join(folder, madeLibrary))) break;

    path = folder;
    const beginnings = texts.filter(text => /^(pub )?fn main\(/m.test(text)).length;
    if (beginnings > 1) return { path: file };
    if (beginnings === 1) return { path, around: await programAbove(path, folders) };
    if (existsSync(join(folder, madeLibrary))) break;
  }
  return { path };
}

async function programAbove(path: string, folders: string[]): Promise<string | undefined> {
  for (const folder of folders.slice(folders.indexOf(path) + 1)) {
    if (existsSync(join(folder, madeLibrary)) || (await textsIn(folder)).length > 0) return folder;
  }
}

/** From the one that a file lies in up to the one that is open. */
function foldersAround(document: vscode.TextDocument): string[] {
  const last = folderOf(document);
  const folders = [dirname(document.fileName)];
  while (folders[folders.length - 1] !== last && dirname(folders[folders.length - 1]) !== folders[folders.length - 1]) {
    folders.push(dirname(folders[folders.length - 1]));
  }
  return folders;
}

async function textsIn(folder: string): Promise<string[]> {
  const files = (await readdir(folder)).filter(name => name.endsWith(".kf"));
  return Promise.all(files.map(name => readFile(join(folder, name), "utf8")));
}

function show(path: string, output: string) {
  const mistakes = said.get(path) ?? vscode.languages.createDiagnosticCollection();
  said.set(path, mistakes);

  const found = new Map<string, vscode.Diagnostic[]>();
  for (const { file, range, what } of mistakesIn(output)) {
    const mistake = new vscode.Diagnostic(range, what, vscode.DiagnosticSeverity.Error);
    mistake.source = "kaf";
    found.set(file, [...(found.get(file) ?? []), mistake]);
  }

  mistakes.clear();
  found.forEach((list, file) => mistakes.set(vscode.Uri.file(file), list));
}

/** Each is a place and what is wrong, then the line, and then a mark under it. */
function* mistakesIn(output: string) {
  const lines = output.split("\n");
  for (let i = 0; i + 2 < lines.length; i++) {
    const place = /^(.+?):(\d+):(\d+): (.*)$/.exec(lines[i]);
    if (!place) continue;

    const [, file, line, column, what] = place;
    const code = Buffer.from(lines[i + 1].slice(4));
    const marks = lines[i + 2].trim().length;
    const from = Number(column) - 1;
    const letters = (bytes: number) => code.subarray(0, bytes).toString().length;
    yield { file: resolve(file), what, range: new vscode.Range(Number(line) - 1, letters(from), Number(line) - 1, letters(from + marks)) };
    i += 2;
  }
}

/** Everything that it prints. It ends with 1 when something is wrong, and that is no reason to stop. */
function kaf(document: vscode.TextDocument, words: string[]): Promise<string> {
  const program = settings(document).get<string>("kaf") || besideThis;
  return new Promise(done => {
    execFile(program, words, { timeout: 20_000, maxBuffer: 16_000_000 }, (failure, output, complaint) => {
      const hasRun = !failure || typeof failure.code === "number";
      if (!hasRun) vscode.window.showErrorMessage(`${program} did not work: ${failure.message}`);
      if (complaint) vscode.window.showErrorMessage(complaint);
      done(output);
    });
  });
}

function settings(document: vscode.TextDocument) {
  return vscode.workspace.getConfiguration(language, document.uri);
}

function folderOf(document: vscode.TextDocument): string {
  return vscode.workspace.getWorkspaceFolder(document.uri)?.uri.fsPath ?? dirname(document.fileName);
}
