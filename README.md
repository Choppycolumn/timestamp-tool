# Timestamp Tool

一个 Windows 小工具，用来给选定的文件和文件夹修改创建时间和修改时间。

## 使用方法

1. 双击 `Run-TimestampTool.bat`。
2. 点击 `Add files` 选择一个或多个文件。
3. 点击 `Add folder` 添加文件夹；如果要连同文件夹里的内容一起修改，勾选 `Apply recursively to folder contents`。
4. 设置 `Set creation time` 和 `Set modified time` 的时间。
5. 点击 `Apply timestamps`，确认后执行。

也可以把文件或文件夹直接拖进列表。

## 注意

- 修改文件时间是不可逆操作，执行前请确认选择范围。
- OneDrive、杀毒软件、备份软件或某些系统保护目录可能会阻止修改部分文件。
- 如果只想改创建时间或只想改修改时间，可以取消另一个复选框。
