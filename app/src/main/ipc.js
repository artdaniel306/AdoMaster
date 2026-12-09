const { BrowserWindow, ipcMain, shell } = require('electron');
const localData = require('./services/localData');
const iterations = require('./services/iterations');
const workItems = require('./services/workItems');
const reminders = require('./services/reminders');
const requirementFlow = require('./services/requirementFlow');
const flowState = require('./services/flowState');
const repoConfig = require('./services/repoConfig');
const appConfig = require('./services/appConfig');
const gitCommit = require('./services/gitCommit');
const branchGraph = require('./services/branchGraph');
const pipelines = require('./services/pipelines');
const afterDeploy = require('./services/afterDeploy');
const testRecord = require('./services/testRecord');
const bugReport = require('./services/bugReport');
const upagentRelease = require('./services/upagentRelease');
const localDeploy = require('./services/localDeploy');
const upagentConnection = require('./services/upagentConnection');
const upagentReleaseDb = require('./services/upagentReleaseDb');
const userGuide = require('./services/userGuide');
const manualDeploy = require('./services/manualDeploy');
const customerDeploy = require('./services/customerDeploy');
const customerImages = require('./services/customerImages');
const prodRestart = require('./services/prodRestart');
const repoSync = require('./services/repoSync');
const prodSync = require('./services/prodSync');

/**
 * IPC channel → service 對照。renderer 只能透過 preload 暴露的 window.api 呼叫這些 channel。
 * 新增功能時：services/ 寫邏輯 → 這裡註冊 channel → preload 加一個對應方法。
 */
function registerIpcHandlers() {
  ipcMain.handle('iterations:load', () => iterations.loadIterations());
  ipcMain.handle('iterations:sync', () => iterations.syncIterations());

  ipcMain.handle('workitems:fetch', (_e, params) => workItems.fetchWorkItems(params));
  ipcMain.handle('workitems:comments', (_e, { id, top } = {}) => workItems.fetchComments({ id, top }));
  // 開發流程提醒（Description 視窗的「提醒 Commit」；選單「開發指標 → 流程提醒…」）
  ipcMain.handle('reminders:remindCommit', (_e, { id } = {}) => reminders.remindCommit({ id }));
  ipcMain.handle('reminders:summary', () => reminders.reminderSummary());

  ipcMain.handle('flow:fetch', (_e, params) => requirementFlow.fetchRequirementFlow(params));
  ipcMain.handle('flow:createTask', (_e, params) => requirementFlow.createDefaultTask(params));
  ipcMain.handle('flow:updateState', (_e, params) => requirementFlow.updateRequirementStateInAdo(params));
  ipcMain.handle('flow:loadState', () => flowState.loadFlowState());
  ipcMain.handle('flow:setCheck', (_e, params) => requirementFlow.setFlowCheck(params));
  ipcMain.handle('flow:skipDeploy', (_e, params) => requirementFlow.skipDeployCheck(params));
  ipcMain.handle('flow:setPlan', (_e, params) => requirementFlow.setPlan(params));
  ipcMain.handle('flow:setCommits', (_e, params) => requirementFlow.setCommits(params));
  ipcMain.handle('flow:setTestRecord', (_e, params) => testRecord.saveTestRecord(params));
  ipcMain.handle('flow:testImages', (_e, params) => testRecord.loadTestImages(params));
  ipcMain.handle('flow:createBug', (_e, params) => bugReport.createBug(params));
  ipcMain.handle('flow:mergeStatus', (_e, { id, stage } = {}) => requirementFlow.deployMergeStatus({ id, stage }));
  ipcMain.handle('flow:mergeDeploy', (_e, { id, stage } = {}) => requirementFlow.mergeDeploy({ id, stage }));
  ipcMain.handle('flow:pipelineRuns', (_e, { id, stage } = {}) => pipelines.deployPipelineRuns({ id, stage }));
  ipcMain.handle('flow:afterDeploy', (_e, params) => afterDeploy.runAfterDeploy(params));
  // 監視 SaaS 佈版狀態：所有 Pipeline 最近的 Run；手動重啟測試環境 App Service
  ipcMain.handle('saasMonitor:runs', () => pipelines.monitorPipelineRuns());
  ipcMain.handle('saasMonitor:restartTest', (_e, params) => afterDeploy.restartTestAppService(params));
  ipcMain.handle('upagentRelease:status', (_e, { id, stage, target } = {}) => upagentRelease.releaseStatus({ id, stage, target }));
  ipcMain.handle('upagentRelease:run', (e, params) =>
    upagentRelease.runRelease((channel, payload) => !e.sender.isDestroyed() && e.sender.send(channel, payload), params)
  );
  ipcMain.handle('upagentRelease:cancel', () => upagentRelease.cancelRelease());
  ipcMain.handle('localDeploy:status', (_e, { id, stage } = {}) => localDeploy.localDeployStatus({ id, stage }));
  ipcMain.handle('localDeploy:run', (e, params) =>
    localDeploy.runLocalDeploy((channel, payload) => !e.sender.isDestroyed() && e.sender.send(channel, payload), params)
  );
  ipcMain.handle('localDeploy:cancel', () => localDeploy.cancelLocalDeploy());
  // 手動佈版（選單「版本控制」）：進度以 manualDeploy:update / manualDeploy:log 廣播給所有視窗
  ipcMain.handle('manualDeploy:preview', (_e, params) => manualDeploy.preview(params));
  ipcMain.handle('manualDeploy:start', (_e, params) => manualDeploy.start(params));
  ipcMain.handle('manualDeploy:cancel', (_e, { id } = {}) => manualDeploy.cancel({ id }));
  ipcMain.handle('manualDeploy:retry', (_e, { id, rerunAction } = {}) => manualDeploy.retry({ id, rerunAction }));
  ipcMain.handle('manualDeploy:dismiss', (_e, { id } = {}) => manualDeploy.dismiss({ id }));
  ipcMain.handle('manualDeploy:list', () => manualDeploy.list());
  ipcMain.handle('manualDeploy:showOutput', (_e, { id } = {}) => manualDeploy.showOutput({ id }));
  ipcMain.handle('manualDeploy:customers', () => customerDeploy.customers());
  ipcMain.handle('manualDeploy:prodHead', (_e, { repo } = {}) => customerDeploy.prodHead({ repo }));
  // 查看客戶發佈版本：客戶環境 build 過的 image tar 與對應的 commit（只讀）
  ipcMain.handle('customerImages:customers', () => customerImages.listCustomers());
  ipcMain.handle('customerImages:list', (_e, { target, customer } = {}) => customerImages.listImages({ target, customer }));
  ipcMain.handle('customerImages:reveal', (_e, { target, customer, repo, file } = {}) => customerImages.revealImage({ target, customer, repo, file }));
  // 正式環境排程重啟（Azure Automation Schedule + Runbook）
  ipcMain.handle('prodRestart:options', () => prodRestart.restartOptions());
  ipcMain.handle('prodRestart:list', () => prodRestart.listSchedules());
  ipcMain.handle('prodRestart:create', (_e, params) => prodRestart.createSchedules(params));
  ipcMain.handle('prodRestart:loadSettings', () => prodRestart.loadSettings());
  ipcMain.handle('prodRestart:saveSettings', (_e, params) => prodRestart.saveSettings(params));
  ipcMain.handle('prodRestart:delete', (_e, { name } = {}) => prodRestart.deleteSchedule({ name }));
  ipcMain.handle('upagentConnection:status', () => upagentConnection.connectionStatus());
  ipcMain.handle('upagentConnection:switch', (_e, { target } = {}) => upagentConnection.switchConnection({ target }));
  ipcMain.handle('upagentConnection:loadSettings', () => upagentConnection.loadConnectionSettings());
  ipcMain.handle('upagentConnection:saveSettings', (_e, params) => upagentConnection.saveConnectionSettings(params));
  ipcMain.handle('upagentConnection:pickFile', (e, current) => upagentConnection.pickConfigFile(BrowserWindow.fromWebContents(e.sender), current));
  ipcMain.handle('upagentConnection:pickExe', (e, current) => upagentConnection.pickExeFile(BrowserWindow.fromWebContents(e.sender), current));
  ipcMain.handle('upagentReleaseDb:loadSettings', () => upagentReleaseDb.loadReleaseDbSettings());
  ipcMain.handle('upagentReleaseDb:saveSettings', (_e, params) => upagentReleaseDb.saveReleaseDbSettings(params));
  ipcMain.handle('upagentReleaseDb:pickPsql', (e, current) => upagentReleaseDb.pickPsql(BrowserWindow.fromWebContents(e.sender), current));
  // 雲端同步所有 repository（shell/Sync-Repos.ps1）：輸出以 repoSync:log 送給呼叫的視窗
  ipcMain.handle('repoSync:run', (e, { fetchOnly } = {}) =>
    repoSync.runSync((channel, payload) => !e.sender.isDestroyed() && e.sender.send(channel, payload), { fetchOnly: !!fetchOnly })
  );
  ipcMain.handle('repoSync:cancel', () => repoSync.cancelSync());
  // 手動把 prodBranch 反向 merge 回所有 feature branch（同正式環境佈版後的反向 merge）
  ipcMain.handle('prodSync:run', (_e, params) => prodSync.syncProdToFeatures(params));
  ipcMain.handle('repos:config', () => repoConfig.loadRepoConfig());
  ipcMain.handle('repos:checkCommit', (_e, params) => gitCommit.checkCommit(params));
  ipcMain.handle('repos:branchGraph', (_e, params) => branchGraph.branchGraph(params));

  const senderWindow = (e) => BrowserWindow.fromWebContents(e.sender);
  ipcMain.handle('repos:loadSettings', () => repoConfig.loadRepoSettings());
  ipcMain.handle('repos:saveSettings', (_e, params) => repoConfig.saveRepoSettings(params));
  ipcMain.handle('repos:pickFolder', (e, defaultPath) => repoConfig.pickRepoFolder(senderWindow(e), defaultPath));
  ipcMain.handle('env:loadSettings', () => appConfig.loadEnvSettings());
  ipcMain.handle('env:saveSettings', (_e, params) => appConfig.saveEnvSettings(params));
  ipcMain.handle('localData:export', (e, localStorageItems) => localData.exportLocalData(senderWindow(e), localStorageItems));
  ipcMain.handle('localData:pickImport', (e) => localData.pickImportZip(senderWindow(e)));
  ipcMain.handle('localData:applyImport', () => localData.applyImport());

  ipcMain.handle('help:load', () => userGuide.loadUserGuide());
  ipcMain.handle('shell:open', (_e, url) => {
    if (typeof url === 'string' && /^https:\/\//i.test(url)) return shell.openExternal(url);
  });
}

module.exports = { registerIpcHandlers };
