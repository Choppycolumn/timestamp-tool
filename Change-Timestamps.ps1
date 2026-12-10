function Get-ComparablePath {
    param([string]$Path)

    $full = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        $full = $full.TrimEnd('\', '/')
    }

    return $full
}

function Test-DirectoryLink {
    param($Item)

    # Junctions, directory symbolic links, and mounted volumes.
    # Windows PowerShell 5.1 applies timestamp changes to the link target,
    # so these entries are skipped instead of being followed or modified.
    $attributes = $Item.Attributes
    $isReparse = ($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if (-not $isReparse) {
        return $false
    }

    $isDirectory = ($attributes -band [System.IO.FileAttributes]::Directory) -ne 0
    if ($isDirectory) {
        return $true
    }

    return [bool]$Item.PSIsContainer
}

function ConvertTo-SecondPrecision {
    param([datetime]$Value)

    # Match the picker, which shows whole seconds and hides fractions.
    $clockTime = New-Object -TypeName datetime -ArgumentList @(
        $Value.Year,
        $Value.Month,
        $Value.Day,
        $Value.Hour,
        $Value.Minute,
        $Value.Second
    )
    return [datetime]::SpecifyKind($clockTime, [System.DateTimeKind]::Local)
}

function Add-Target {
    param(
        [System.Collections.IList]$Items,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return 'empty'
    }

    try {
        $resolved = Get-ComparablePath -Path $Path
    }
    catch {
        return 'invalid'
    }

    if (-not (Test-Path -LiteralPath $resolved)) {
        return 'missing'
    }

    foreach ($item in @($Items)) {
        if ([string]::Equals([string]$item, $resolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            return 'duplicate'
        }
    }

    [void]$Items.Add($resolved)
    return 'added'
}

function Add-DirectoryContents {
    param(
        [string]$Root,
        [System.Collections.Generic.List[string]]$Paths,
        [System.Collections.Generic.HashSet[string]]$Directories,
        [System.Collections.Generic.List[string]]$SkippedLinks,
        [System.Collections.Generic.List[string]]$ListErrors,
        [System.Collections.Generic.HashSet[string]]$VisitedDirs
    )

    $pending = New-Object 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Root)

    while ($pending.Count -gt 0) {
        $current = $pending.Dequeue()
        if (-not $VisitedDirs.Add($current)) {
            continue
        }

        try {
            $children = @(Get-ChildItem -LiteralPath $current -Force -ErrorAction Stop)
        }
        catch {
            $ListErrors.Add(('Cannot list: {0} - {1}' -f $current, $_.Exception.Message))
            continue
        }

        foreach ($child in $children) {
            try {
                if (Test-DirectoryLink $child) {
                    $SkippedLinks.Add((Get-ComparablePath -Path $child.FullName))
                    continue
                }

                $fullName = Get-ComparablePath -Path $child.FullName
                $Paths.Add($fullName)
                $isDirectory = ($child.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0
                if ($isDirectory -or $child.PSIsContainer) {
                    [void]$Directories.Add($fullName)
                    $pending.Enqueue($fullName)
                }
            }
            catch {
                $ListErrors.Add(('Cannot read an item in {0}: {1}' -f $current, $_.Exception.Message))
            }
        }
    }
}

function Get-ItemsToUpdate {
    param(
        [System.Collections.IEnumerable]$Targets,
        [bool]$RecurseFolders
    )

    $paths = New-Object 'System.Collections.Generic.List[string]'
    $directories = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $skippedLinks = New-Object 'System.Collections.Generic.List[string]'
    $listErrors = New-Object 'System.Collections.Generic.List[string]'
    $visitedDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($target in @($Targets)) {
        $targetPath = [string]$target
        if ([string]::IsNullOrWhiteSpace($targetPath)) {
            continue
        }

        if (-not (Test-Path -LiteralPath $targetPath)) {
            $listErrors.Add(('Not found: {0}' -f $targetPath))
            continue
        }

        try {
            $item = Get-Item -LiteralPath $targetPath -Force -ErrorAction Stop
        }
        catch {
            $listErrors.Add(('Cannot read: {0} - {1}' -f $targetPath, $_.Exception.Message))
            continue
        }

        if (Test-DirectoryLink $item) {
            $skippedLinks.Add((Get-ComparablePath -Path $item.FullName))
            continue
        }

        try {
            $fullName = Get-ComparablePath -Path $item.FullName
        }
        catch {
            $listErrors.Add(('Cannot read: {0} - {1}' -f $targetPath, $_.Exception.Message))
            continue
        }

        $paths.Add($fullName)
        $isDirectory = ($item.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0
        if ($isDirectory -or $item.PSIsContainer) {
            [void]$directories.Add($fullName)
            if ($RecurseFolders) {
                Add-DirectoryContents -Root $fullName -Paths $paths -Directories $directories -SkippedLinks $skippedLinks -ListErrors $listErrors -VisitedDirs $visitedDirs
            }
        }
    }

    $deduped = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $directoryCount = 0
    foreach ($path in $paths) {
        if ($seen.Add($path)) {
            $deduped.Add($path)
            if ($directories.Contains($path)) {
                $directoryCount = $directoryCount + 1
            }
        }
    }

    $dedupedLinks = New-Object 'System.Collections.Generic.List[string]'
    $seenLinks = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $skippedLinks) {
        if ($seenLinks.Add($path)) {
            $dedupedLinks.Add($path)
        }
    }

    return [pscustomobject]@{
        Items = $deduped
        DirectoryCount = $directoryCount
        SkippedLinks = $dedupedLinks
        ListErrors = $listErrors
    }
}

function Set-ItemTimes {
    param(
        [string]$Path,
        $CreationTime,
        $ModifiedTime
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (Test-DirectoryLink $item) {
        return 'directory-link'
    }

    # Accept either a DateTime or a Nullable DateTime. PowerShell 7 unwraps
    # Nullable parameters, so HasValue is not reliable across Windows PowerShell
    # and PowerShell 7.
    $creationValue = $null
    $modifiedValue = $null
    if ($CreationTime -is [datetime]) {
        $creationValue = [datetime]$CreationTime
    }
    elseif ($null -ne $CreationTime -and $CreationTime.HasValue) {
        $creationValue = [datetime]$CreationTime.Value
    }

    if ($ModifiedTime -is [datetime]) {
        $modifiedValue = [datetime]$ModifiedTime
    }
    elseif ($null -ne $ModifiedTime -and $ModifiedTime.HasValue) {
        $modifiedValue = [datetime]$ModifiedTime.Value
    }

    $applied = 0
    $problems = New-Object 'System.Collections.Generic.List[string]'

    if ($null -ne $creationValue) {
        try {
            $item.CreationTime = $creationValue
            $applied = $applied + 1
        }
        catch {
            $problems.Add(('creation time: {0}' -f $_.Exception.Message))
        }
    }

    if ($null -ne $modifiedValue) {
        try {
            $item.LastWriteTime = $modifiedValue
            $applied = $applied + 1
        }
        catch {
            $problems.Add(('modified time: {0}' -f $_.Exception.Message))
        }
    }

    if ($problems.Count -eq 0) {
        return $null
    }

    $detail = $problems -join '; '
    if ($applied -gt 0) {
        return ('Partial update. {0}' -f $detail)
    }

    return $detail
}

if ($MyInvocation.InvocationName -eq '.') {
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Timestamp Tool'
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(760, 560)
$form.Size = New-Object System.Drawing.Size(860, 620)

$main = New-Object System.Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'
$main.Padding = New-Object System.Windows.Forms.Padding(12)
$main.RowCount = 5
$main.ColumnCount = 1
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 36)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 45)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 116)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 48)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 55)))
$form.Controls.Add($main)

$header = New-Object System.Windows.Forms.Label
$header.Text = 'Select files/folders, choose timestamps, then apply.'
$header.Dock = 'Fill'
$header.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$header.TextAlign = 'MiddleLeft'
$main.Controls.Add($header, 0, 0)

$targetsPanel = New-Object System.Windows.Forms.TableLayoutPanel
$targetsPanel.Dock = 'Fill'
$targetsPanel.ColumnCount = 2
$targetsPanel.RowCount = 1
$targetsPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$targetsPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 132)))
$main.Controls.Add($targetsPanel, 0, 1)

$targetList = New-Object System.Windows.Forms.ListBox
$targetList.Dock = 'Fill'
$targetList.IntegralHeight = $false
$targetList.HorizontalScrollbar = $true
$targetList.SelectionMode = 'MultiExtended'
$targetList.AllowDrop = $true
$targetsPanel.Controls.Add($targetList, 0, 0)

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.Dock = 'Fill'
$buttons.FlowDirection = 'TopDown'
$buttons.WrapContents = $false
$buttons.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$targetsPanel.Controls.Add($buttons, 1, 0)

$addFilesButton = New-Object System.Windows.Forms.Button
$addFilesButton.Text = 'Add files'
$addFilesButton.Width = 112
$addFilesButton.Height = 30
$buttons.Controls.Add($addFilesButton)

$addFolderButton = New-Object System.Windows.Forms.Button
$addFolderButton.Text = 'Add folder'
$addFolderButton.Width = 112
$addFolderButton.Height = 30
$buttons.Controls.Add($addFolderButton)

$removeButton = New-Object System.Windows.Forms.Button
$removeButton.Text = 'Remove'
$removeButton.Width = 112
$removeButton.Height = 30
$buttons.Controls.Add($removeButton)

$clearButton = New-Object System.Windows.Forms.Button
$clearButton.Text = 'Clear'
$clearButton.Width = 112
$clearButton.Height = 30
$buttons.Controls.Add($clearButton)

$settings = New-Object System.Windows.Forms.TableLayoutPanel
$settings.Dock = 'Fill'
$settings.ColumnCount = 3
$settings.RowCount = 3
$settings.Padding = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 150)))
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 240)))
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$main.Controls.Add($settings, 0, 2)

$setCreationCheck = New-Object System.Windows.Forms.CheckBox
$setCreationCheck.Text = 'Set creation time'
$setCreationCheck.Checked = $true
$setCreationCheck.Dock = 'Fill'
$settings.Controls.Add($setCreationCheck, 0, 0)

$creationPicker = New-Object System.Windows.Forms.DateTimePicker
$creationPicker.Format = 'Custom'
$creationPicker.CustomFormat = 'yyyy-MM-dd HH:mm:ss'
$creationPicker.ShowUpDown = $true
$creationPicker.Width = 210
$settings.Controls.Add($creationPicker, 1, 0)

$creationNowButton = New-Object System.Windows.Forms.Button
$creationNowButton.Text = 'Now'
$creationNowButton.Width = 72
$settings.Controls.Add($creationNowButton, 2, 0)

$setModifiedCheck = New-Object System.Windows.Forms.CheckBox
$setModifiedCheck.Text = 'Set modified time'
$setModifiedCheck.Checked = $true
$setModifiedCheck.Dock = 'Fill'
$settings.Controls.Add($setModifiedCheck, 0, 1)

$modifiedPicker = New-Object System.Windows.Forms.DateTimePicker
$modifiedPicker.Format = 'Custom'
$modifiedPicker.CustomFormat = 'yyyy-MM-dd HH:mm:ss'
$modifiedPicker.ShowUpDown = $true
$modifiedPicker.Width = 210
$settings.Controls.Add($modifiedPicker, 1, 1)

$modifiedNowButton = New-Object System.Windows.Forms.Button
$modifiedNowButton.Text = 'Now'
$modifiedNowButton.Width = 72
$settings.Controls.Add($modifiedNowButton, 2, 1)

$recurseCheck = New-Object System.Windows.Forms.CheckBox
$recurseCheck.Text = 'Apply recursively to folder contents'
$recurseCheck.Checked = $false
$recurseCheck.AutoSize = $true
$settings.SetColumnSpan($recurseCheck, 3)
$settings.Controls.Add($recurseCheck, 0, 2)

$actionPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$actionPanel.Dock = 'Fill'
$actionPanel.FlowDirection = 'LeftToRight'
$main.Controls.Add($actionPanel, 0, 3)

$applyButton = New-Object System.Windows.Forms.Button
$applyButton.Text = 'Apply timestamps'
$applyButton.Width = 140
$applyButton.Height = 32
$actionPanel.Controls.Add($applyButton)

$openLocationButton = New-Object System.Windows.Forms.Button
$openLocationButton.Text = 'Open script folder'
$openLocationButton.Width = 132
$openLocationButton.Height = 32
$actionPanel.Controls.Add($openLocationButton)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Dock = 'Fill'
$logBox.Multiline = $true
$logBox.WordWrap = $false
$logBox.ScrollBars = 'Both'
$logBox.ReadOnly = $true
$main.Controls.Add($logBox, 0, 4)

$appendLog = {
    param([string]$Message)
    $timestamp = Get-Date -Format 'HH:mm:ss'
    $logBox.AppendText(('[{0}] {1}{2}' -f $timestamp, $Message, [Environment]::NewLine))
}

$writeLimited = {
    param(
        [string]$Title,
        $Entries,
        [int]$Limit = 30
    )

    $all = @($Entries)
    if ($all.Count -eq 0) {
        return
    }

    & $appendLog $Title
    $shown = 0
    foreach ($entry in $all) {
        if ($shown -ge $Limit) {
            break
        }

        & $appendLog ('  {0}' -f $entry)
        $shown = $shown + 1
    }

    if ($all.Count -gt $Limit) {
        & $appendLog ('  ... and {0} more' -f ($all.Count - $Limit))
    }
}

$addListedPath = {
    param([string]$Path)

    $status = Add-Target -Items $targetList.Items -Path $Path
    if ($status -eq 'missing') {
        & $appendLog ('Not added (not found): {0}' -f $Path)
    }
    elseif ($status -eq 'invalid') {
        & $appendLog ('Not added (invalid path): {0}' -f $Path)
    }
}

$addListedPaths = {
    param($Paths)

    # A single dropped path can arrive as a string. Casting keeps that path whole;
    # wrapping it with @() would walk its characters.
    if ($null -eq $Paths) {
        return
    }

    $targetList.BeginUpdate()
    try {
        foreach ($path in [string[]]$Paths) {
            & $addListedPath -Path $path
        }
    }
    finally {
        $targetList.EndUpdate()
    }
}

$removeSelected = {
    $selected = @($targetList.SelectedItems)
    if ($selected.Count -eq 0) {
        & $appendLog 'Select one or more items to remove.'
        return
    }

    foreach ($item in $selected) {
        [void]$targetList.Items.Remove($item)
    }
}

$targetList.Add_DragEnter({
    if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $_.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    }
    else {
        $_.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
})

$targetList.Add_DragDrop({
    try {
        $dropped = $_.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        & $addListedPaths -Paths $dropped
    }
    catch {
        & $appendLog ('Could not add dropped items: {0}' -f $_.Exception.Message)
    }
})

$targetList.Add_KeyDown({
    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Delete) {
        & $removeSelected
        $_.Handled = $true
        $_.SuppressKeyPress = $true
    }
    elseif ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::A) {
        $targetList.BeginUpdate()
        try {
            for ($i = 0; $i -lt $targetList.Items.Count; $i = $i + 1) {
                $targetList.SetSelected($i, $true)
            }
        }
        finally {
            $targetList.EndUpdate()
        }

        $_.Handled = $true
        $_.SuppressKeyPress = $true
    }
})

$addFilesButton.Add_Click({
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Multiselect = $true
    $dialog.CheckFileExists = $true
    $dialog.Title = 'Select files'
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        & $addListedPaths -Paths $dialog.FileNames
    }
})

$addFolderButton.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Select a folder. Repeat this action to add more folders.'
    $dialog.ShowNewFolderButton = $false
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        & $addListedPath -Path $dialog.SelectedPath
    }
})

$removeButton.Add_Click($removeSelected)

$clearButton.Add_Click({
    $targetList.Items.Clear()
})

$creationNowButton.Add_Click({
    $creationPicker.Value = Get-Date
})

$modifiedNowButton.Add_Click({
    $modifiedPicker.Value = Get-Date
})

$setCreationCheck.Add_CheckedChanged({
    $creationPicker.Enabled = $setCreationCheck.Checked
    $creationNowButton.Enabled = $setCreationCheck.Checked
})

$setModifiedCheck.Add_CheckedChanged({
    $modifiedPicker.Enabled = $setModifiedCheck.Checked
    $modifiedNowButton.Enabled = $setModifiedCheck.Checked
})

$openLocationButton.Add_Click({
    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
        [System.Windows.Forms.MessageBox]::Show($form, 'The script path is not available.', 'Cannot open folder', 'OK', 'Information') | Out-Null
        return
    }

    try {
        Start-Process explorer.exe -ArgumentList "/select,`"$PSCommandPath`""
    }
    catch {
        & $appendLog ('Could not open the script folder: {0}' -f $_.Exception.Message)
    }
})

$applyButton.Add_Click({
    if ($targetList.Items.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show($form, 'Add at least one file or folder.', 'Nothing selected', 'OK', 'Information') | Out-Null
        return
    }

    if (-not $setCreationCheck.Checked -and -not $setModifiedCheck.Checked) {
        [System.Windows.Forms.MessageBox]::Show($form, 'Select at least one timestamp to update.', 'Nothing to update', 'OK', 'Information') | Out-Null
        return
    }

    $busyButtons = @($addFilesButton, $addFolderButton, $removeButton, $clearButton, $applyButton)
    foreach ($button in $busyButtons) {
        $button.Enabled = $false
    }

    $form.UseWaitCursor = $true
    $applyLog = New-Object System.Text.StringBuilder
    try {
        & $appendLog 'Reading selected items...'
        $logBox.Refresh()

        $plan = Get-ItemsToUpdate -Targets $targetList.Items -RecurseFolders $recurseCheck.Checked
        & $writeLimited 'Could not read some paths:' $plan.ListErrors
        & $writeLimited 'Skipped directory links:' $plan.SkippedLinks

        $creationTime = $null
        $modifiedTime = $null
        if ($setCreationCheck.Checked) {
            $creationTime = ConvertTo-SecondPrecision -Value $creationPicker.Value
        }

        if ($setModifiedCheck.Checked) {
            $modifiedTime = ConvertTo-SecondPrecision -Value $modifiedPicker.Value
        }

        if ($null -ne $creationTime) {
            $creationText = 'Creation time: {0:yyyy-MM-dd HH:mm:ss}' -f $creationTime
        }
        else {
            $creationText = 'Creation time: unchanged'
        }

        if ($null -ne $modifiedTime) {
            $modifiedText = 'Modified time: {0:yyyy-MM-dd HH:mm:ss}' -f $modifiedTime
        }
        else {
            $modifiedText = 'Modified time: unchanged'
        }

        $form.UseWaitCursor = $false
        if ($plan.Items.Count -eq 0) {
            $emptyLines = New-Object 'System.Collections.Generic.List[string]'
            $emptyLines.Add('No files or folders will be updated.')
            if ($plan.SkippedLinks.Count -gt 0) {
                $emptyLines.Add(('Directory links skipped: {0}.' -f $plan.SkippedLinks.Count))
            }

            if ($plan.ListErrors.Count -gt 0) {
                $emptyLines.Add(('Unreadable paths: {0}. See the log for details.' -f $plan.ListErrors.Count))
            }

            [System.Windows.Forms.MessageBox]::Show($form, ($emptyLines -join [Environment]::NewLine), 'Nothing to update', 'OK', 'Information') | Out-Null
            return
        }

        $messageLines = New-Object 'System.Collections.Generic.List[string]'
        $messageLines.Add(('This will update {0} item(s).' -f $plan.Items.Count))
        $messageLines.Add('')
        $messageLines.Add($creationText)
        $messageLines.Add($modifiedText)
        if ($recurseCheck.Checked -and $plan.DirectoryCount -gt 0) {
            $messageLines.Add('')
            $messageLines.Add('Folder contents are included.')
        }
        elseif ($plan.DirectoryCount -gt 0) {
            $messageLines.Add('')
            $messageLines.Add('Folders are included, but their contents will not be changed.')
        }

        if ($plan.SkippedLinks.Count -gt 0) {
            $messageLines.Add(('Directory links skipped: {0}. Their contents will not be changed.' -f $plan.SkippedLinks.Count))
        }

        if ($plan.ListErrors.Count -gt 0) {
            $messageLines.Add(('Could not list {0} path(s). Their contents were left out.' -f $plan.ListErrors.Count))
        }

        $messageLines.Add('')
        $messageLines.Add('This cannot be undone. Continue?')

        $confirm = [System.Windows.Forms.MessageBox]::Show(
            $form,
            ($messageLines -join [Environment]::NewLine),
            'Confirm timestamp update',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) {
            & $appendLog 'Canceled. No timestamps were changed.'
            return
        }

        $form.UseWaitCursor = $true
        & $appendLog ('Applying to {0} item(s). {1}. {2}.' -f $plan.Items.Count, $creationText, $modifiedText)
        $logBox.Refresh()

        $success = 0
        $failed = 0
        $skippedNow = 0
        $processed = 0
        foreach ($path in $plan.Items) {
            $processed = $processed + 1
            $stamp = Get-Date -Format 'HH:mm:ss'
            try {
                $result = Set-ItemTimes -Path $path -CreationTime $creationTime -ModifiedTime $modifiedTime
                if ($result -eq 'directory-link') {
                    $skippedNow = $skippedNow + 1
                    [void]$applyLog.AppendLine(('[{0}] Skipped directory link: {1}' -f $stamp, $path))
                }
                elseif ($result) {
                    $failed = $failed + 1
                    [void]$applyLog.AppendLine(('[{0}] Failed: {1} - {2}' -f $stamp, $path, $result))
                }
                else {
                    $success = $success + 1
                    [void]$applyLog.AppendLine(('[{0}] Updated: {1}' -f $stamp, $path))
                }
            }
            catch {
                $failed = $failed + 1
                [void]$applyLog.AppendLine(('[{0}] Failed: {1} - {2}' -f $stamp, $path, $_.Exception.Message))
            }

            if (($processed % 40) -eq 0 -and $applyLog.Length -gt 0) {
                $logBox.AppendText($applyLog.ToString())
                $applyLog.Length = 0
                $logBox.Refresh()
            }
        }

        if ($applyLog.Length -gt 0) {
            $logBox.AppendText($applyLog.ToString())
            $applyLog.Length = 0
        }

        $summary = 'Done. Updated: {0}. Failed: {1}.' -f $success, $failed
        $linkSkipCount = $plan.SkippedLinks.Count + $skippedNow
        if ($linkSkipCount -gt 0) {
            $summary += (' Directory links skipped: {0}.' -f $linkSkipCount)
        }

        if ($plan.ListErrors.Count -gt 0) {
            $summary += (' Unreadable paths: {0}.' -f $plan.ListErrors.Count)
        }

        & $appendLog $summary
        $icon = 'Information'
        if ($failed -gt 0 -or $plan.ListErrors.Count -gt 0) {
            $icon = 'Warning'
        }

        [System.Windows.Forms.MessageBox]::Show($form, $summary, 'Finished', 'OK', $icon) | Out-Null
    }
    catch {
        if ($applyLog -and $applyLog.Length -gt 0 -and -not $logBox.IsDisposed) {
            $logBox.AppendText($applyLog.ToString())
            $applyLog.Length = 0
        }

        & $appendLog ('Failed: {0}' -f $_.Exception.Message)
        if (-not $form.IsDisposed) {
            [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, 'Timestamp Tool', 'OK', 'Error') | Out-Null
        }
    }
    finally {
        if ($applyLog -and $applyLog.Length -gt 0 -and -not $logBox.IsDisposed) {
            $logBox.AppendText($applyLog.ToString())
        }

        if (-not $form.IsDisposed) {
            foreach ($button in $busyButtons) {
                $button.Enabled = $true
            }

            $form.UseWaitCursor = $false
        }
    }
})

& $appendLog 'Ready. You can also drag files or folders into the list.'

[void]$form.ShowDialog()
