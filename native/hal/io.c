// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright The C47 Authors
// Modified for C47 RPN (2026-11): copied from the engine's src/c47-gtk/hal/io.c; file dialogs and
// the warning box go to the app, files are written through a temporary file and renamed into
// place, and state files are checked before the engine reads them.

#include "c47.h"

static char *c47rpnCurrentDir(void) {
  static char dir[C47_PATH_MAX];
  if(getcwd(dir, sizeof(dir)) == NULL) {
    strcpy(dir, ".");
  }
  return dir;
}
#if defined(WIN32)
  // C47 RPN: the app's manifest makes UTF-8 the code page, so fopen and MoveFileExA take its UTF-8 paths.
  #include <io.h>
  #include <windows.h>
  #define fsync _commit
#endif
#include <unistd.h>   // C47 RPN: copied from src/c47-gtk/hal/io.c; file dialogs and the warning box go to the app

#pragma GCC diagnostic ignored "-Wunused-parameter"

static FILE *_ioFileHandle = NULL;

// C47 RPN: a file opened for writing is written to "<name>.tmp" and renamed over the real one
// when closed, so a write cut short leaves the previous file whole. A phone's R47 memory was
// cut at 32 KB of 1.2 MB (2026-11-28): it then loaded as garbage, in the C47 key arrangement,
// and the engine refused to save it again ("non-permanent layout"), so it never recovered.
static char _ioWriteTarget[C47_PATH_MAX];
static char _ioWriteTemp[C47_PATH_MAX + 8];
// Whether the last file written reached its place (c47rpn_save_state reads it).
static int  _ioLastWriteOk = 1;

int c47rpnLastWriteOk(void) {
  return _ioLastWriteOk;
}

char _ioFileNameOverride[C47_PATH_MAX] = {0};

int create_dir(char * dir) {
  int ret;
  #if defined(WIN32)
    ret = mkdir( dir );
  #else // !WIN32
    ret = mkdir( dir, 0775);
  #endif // WIN32

  if(ret != 0 && errno != EEXIST) {
    return -1;
  }
  else {
    return 0;
  }
}


// C47 RPN: no file chooser yet. The app will offer one later (share sheet / document picker);
// until then the engine's own fixed files (backup, SAVE, programs library, ALLPGMS) work.
// A file the app chose (c47rpn_load_state) answers the engine's next file selection, once.
static char c47rpnChosenFile[C47_PATH_MAX];

void c47rpnChooseFile(const char *path) {
  strncpy(c47rpnChosenFile, path ? path : "", sizeof(c47rpnChosenFile) - 1);
  c47rpnChosenFile[sizeof(c47rpnChosenFile) - 1] = 0;
}

int file_selection_screen(const char * title, const char * base_dir, const char * ext, int disp_save, int overwrite_check, void * data) {
  if(c47rpnChosenFile[0] == 0) {
    return FILE_CANCEL;
  }
  strcpy((char *)data, c47rpnChosenFile);
  c47rpnChosenFile[0] = 0;
  return FILE_OK;
}


static void rememberFolder(char * folder, const char * filename) {
  int i = strlen(filename);
  while(i > 0 && filename[i-1] != '/' && filename[i-1] != '\\') {
    i--;
  }
  if(i > 1 && i <= C47_PATH_MAX) {
    memcpy(folder, filename, i - 1);
    folder[i - 1] = 0;
  }
}


int _ioFileNameFromFilePath(ioFilePath_t path, char * filename) {
  static char base_dir[C47_PATH_MAX]; // at least exceed the 256 limit
  char * current_dir;
  int ret = 0;

  if(_ioFileNameOverride[0] != '\0') {
    strncpy(filename, _ioFileNameOverride, C47_PATH_MAX - 1);
    filename[C47_PATH_MAX - 1] = '\0';
    memset(_ioFileNameOverride, 0, C47_PATH_MAX);
    return FILE_OK;
  }

  switch(path) {
    case ioPathManualSave:
      if(create_dir("./" SAVE_DIR) != 0) {
        return FILE_ERROR;
      }
      strcpy(filename, SAVE_DIR "/" SAVE_FILE);
      return FILE_OK;

    case ioPathPgmFile:
      if(create_dir("./" LIB_DIR) != 0) {
        return FILE_ERROR;
      }
      strcpy(filename, LIB_DIR "/" LIB_FILE);
      return FILE_OK;

    case ioPathTestPgms:
      strcpy(filename, "res/testPgms/testPgms.bin");
      return FILE_OK;

    case ioPathBackup:
      strcpy(filename, CALCMODEL == USER_C47 ? "backup.cfg" : "backupR47.cfg");
      return FILE_OK;

    case ioPathRegDump:
      //if(create_dir("./" SAVE_DIR) != 0) {
      //  return FILE_ERROR;
      //}
      //strcpy(filename, SAVE_DIR "/regx-");
      //getTimeStampString(filename + strlen(filename));
      //strcat(filename, ".tsv");
      return FILE_OK;

    case ioPathRegExport:
    case ioPathRegImport:
      current_dir = c47rpnCurrentDir();
      strcpy(base_dir, current_dir);
      if(create_dir("./" DATA_DIR) != 0) {
        return FILE_ERROR;
      }
      strcat(base_dir, "/" DATA_DIR);
      if(lastFolderData[0] != 0) {
        strcpy(base_dir, lastFolderData);
      }
      if(path == ioPathRegExport) {
        ret = file_selection_screen("Export Register/Flag Data File", base_dir, "*"DATA_EXT, 1, 1, filename);
      }
      else if(path == ioPathRegImport) {
        ret = file_selection_screen("Import Register/Flag Data File", base_dir, "*"DATA_EXT, 0, 0, filename);
      }
      if(ret == FILE_OK) {
        rememberFolder(lastFolderData, filename);
      }
      
      return ret;

    case ioPathSaveStateFile:
    case ioPathLoadStateFile:
      current_dir = c47rpnCurrentDir();
      strcpy(base_dir, current_dir);
      if(create_dir("./" STATE_DIR) != 0) {
        return FILE_ERROR;
      }
      strcat(base_dir, "/" STATE_DIR);
      if(lastFolderState[0] != 0) {
        strcpy(base_dir, lastFolderState);
      }
      if(path == ioPathSaveStateFile) {
        ret = file_selection_screen("Save State File", base_dir, "*"STATE_EXT, 1, 1, filename);
      }
      else if(path == ioPathLoadStateFile) {
        ret = file_selection_screen("Load State File", base_dir, "*"STATE_EXT, 0, 0, filename);
      }
      if(ret == FILE_OK) {
        rememberFolder(lastFolderState, filename);
      }
      
      return ret;

    case ioPathExportRTFProgram:
    case ioPathSaveProgram:
    case ioPathLoadProgram:
      current_dir = c47rpnCurrentDir();
      strcpy(base_dir, current_dir);
      if(create_dir("./" PROGRAMS_DIR) != 0) {
        return 0;
      }
      strcat(base_dir, "/" PROGRAMS_DIR);
      if(lastFolderPrograms[0] != 0) {
        strcpy(base_dir, lastFolderPrograms);
      }
      if(path == ioPathSaveProgram) {
        // set current label name as default file name
        stringToASCII(tmpStringLabelOrVariableName, filename);
        //strcpy(filename, tmpStringLabelOrVariableName);
        ret = file_selection_screen("Save Program File", base_dir, "*"PRGM_EXT, 1, 1, filename);
      }
      else if(path == ioPathExportRTFProgram) {
        // set current label name as default file name
        stringToASCII(tmpStringLabelOrVariableName, filename);
        //strcpy(filename, tmpStringLabelOrVariableName);
        ret = file_selection_screen("Export Program File RTF", base_dir, "*"RTF_EXT, 1, 1, filename);
      }
      else if(path == ioPathLoadProgram) {
        ret = file_selection_screen("Load Program File", base_dir, "*"PRGM_EXT, 0, 0, filename);
      }
      if(ret == FILE_OK) {
        rememberFolder(lastFolderPrograms, filename);
      }
      
      return ret;


    case ioPathSaveAllPrograms:
    case ioPathExportRTFAllPrograms:
      if(create_dir("./" PROGRAMS_DIR) != 0) {
        return FILE_ERROR;
      }
      if(create_dir("./" PROGRAMS_DIR "/" ALLPROGRAMS_SUBDIR) != 0) {
        return FILE_ERROR;
      }
      // set current label name as default file name
      stringToASCII(tmpStringLabelOrVariableName, filename);
      //strcpy(filename, tmpStringLabelOrVariableName);

      char filename1[C47_PATH_MAX];
      filename1[0] = 0;
      stringCopy(filename1, PROGRAMS_DIR "/" ALLPROGRAMS_SUBDIR "/");
      stringCopy(filename1 + stringByteLength(filename1), filename);
      filename[0] = 0;
      stringCopy(filename, filename1);
      stringCopy(filename + stringByteLength(filename), (path == ioPathSaveAllPrograms) ? PRGM_EXT : (path == ioPathExportRTFAllPrograms) ? RTF_EXT : "ERR");
      //printf("#### Filename:%s\n",filename);
      return FILE_OK;

    default:
      return FILE_ERROR;
  }
}


// C47 RPN: the engine trusts the state files it reads. Two values in one made elsewhere could stop
// the app: a program memory larger than the free memory (resizeProgramMemory() then ends the
// process), and a weekday setting past the 7 days (an index into the day names). Such a file is
// refused before the engine reads it, as a file it cannot read.
static int stateFileAcceptable(FILE *f) {
  char line[64], previous[64] = "";
  const uint32_t current = RAM_SIZE_IN_BLOCKS - TO_C47MEMPTR(beginOfProgramMemory);
  const uint32_t largestFree = numberOfFreeMemoryRegions > 0 ? freeMemoryRegions[numberOfFreeMemoryRegions - 1].sizeInBlocks : 0;
  int ok = 1;
  while(ok && fgets(line, sizeof(line), f) != NULL) {
    const size_t n = strlen(line);
    if(n == sizeof(line) - 1 && line[n - 1] != '\n') {   // a long line (registers, programs): skip the rest of it
      int c;
      while((c = fgetc(f)) != EOF && c != '\n') {
      }
      previous[0] = 0;
      continue;
    }
    line[strcspn(line, "\r\n")] = 0;
    if(strcmp(previous, "PROGRAMS") == 0) {
      ok = strtoul(line, NULL, 10) <= current + largestFree;
    }
    else if(strcmp(previous, "firstDayOfWeek") == 0 || strcmp(previous, "firstWeekOfYearDay") == 0) {
      ok = strtoul(line, NULL, 10) <= 7;
    }
    snprintf(previous, sizeof(previous), "%s", line);
  }
  rewind(f);
  return ok;
}


int ioFileOpen(ioFilePath_t path, ioFileMode_t mode) {
  assert(_ioFileHandle == NULL);
  const char *filemode;
  static char filename[C47_PATH_MAX];
  strcpy(filename, "untitled");
  fileNameSelected[0]=0;
  int ret = _ioFileNameFromFilePath(path, filename);
  if(ret != FILE_OK) {
    return ret;
  }
  switch(mode) {
    case ioModeRead:   filemode = "rb";  break;
    case ioModeWrite:  filemode = "wb";  break;
    case ioModeUpdate: filemode = "r+b"; break;
    default: return false;
  }
  _ioWriteTarget[0] = 0;
  if(mode == ioModeWrite) {
    snprintf(_ioWriteTemp, sizeof(_ioWriteTemp), "%s.tmp", filename);
    _ioFileHandle = fopen(_ioWriteTemp, filemode);
    if(_ioFileHandle != NULL) {
      snprintf(_ioWriteTarget, sizeof(_ioWriteTarget), "%s", filename);
    }
  }
  else {
    _ioFileHandle = fopen(filename, filemode);
    if(_ioFileHandle != NULL && mode == ioModeRead
       && (path == ioPathLoadStateFile || path == ioPathAutoSave || path == ioPathManualSave)
       && !stateFileAcceptable(_ioFileHandle)) {
      fclose(_ioFileHandle);
      _ioFileHandle = NULL;
    }
  }
  if(_ioFileHandle != NULL) {
    if(mode == ioModeRead) {
      int16_t jj = stringByteLength(filename);
      int16_t kk = max(0, jj - stateFileNameVarLength + 1);
      while(jj>kk) {
        if(filename[jj-1]!='\\' && filename[jj-1]!='/' && filename[jj-1]!=0) {
          jj--;
        }
        else {
          break;
        }
      }
      stringCopy(fileNameSelected, filename + jj);
    }
    return FILE_OK;
  }
  else {
    return FILE_ERROR;
  }
}


void ioFileWrite(const void *buffer, uint32_t size) {
  assert(_ioFileHandle != NULL);
  fwrite(buffer, 1, size, _ioFileHandle);
}


uint32_t ioFileRead(void *buffer, uint32_t size) {
  assert(_ioFileHandle != NULL);
  return fread(buffer, 1, size, _ioFileHandle);
}


void ioFileSeek(uint32_t position) {
  assert(_ioFileHandle != NULL);
  fseek(_ioFileHandle, position, SEEK_SET);
}


void ioFileClose(void) {
  assert(_ioFileHandle != NULL);
  const bool_t written = fflush(_ioFileHandle) == 0 && fsync(fileno(_ioFileHandle)) == 0 && !ferror(_ioFileHandle);
  const bool_t closed = fclose(_ioFileHandle) == 0;
  _ioFileHandle = NULL;
  if(_ioWriteTarget[0] != 0) {
    _ioLastWriteOk = 0;
    if(written && closed) {
      #if defined(WIN32)
        // rename() refuses to replace an existing file on Windows.
        _ioLastWriteOk = MoveFileExA(_ioWriteTemp, _ioWriteTarget, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0;
      #else
        _ioLastWriteOk = rename(_ioWriteTemp, _ioWriteTarget) == 0;
      #endif
    }
    if(!_ioLastWriteOk) {
      remove(_ioWriteTemp);   // the previous file, if any, stays whole
    }
    _ioWriteTarget[0] = 0;
  }
}


int ioEof(void) {
  assert(_ioFileHandle != NULL);
  return feof(_ioFileHandle);
}


void show_warning(char *string) {
  fprintf(stderr, "Warning: %s\n", string);   // C47 RPN: the app shows engine messages later
}


void fnDiskInfo(uint16_t unusedButMandatoryParameter) {
}
