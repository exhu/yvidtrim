;;; Directory Local Variables
;;; For more information see (info "(emacs) Directory Variables")
;;; Syntax: ((MODE . ((VAR . VALUE) ...)) ...)
;;; A MODE of `nil' applies the settings to all buffers in the directory.

((nil . ((project-vc-extra-root-markers . nil)
         (eval . (let* ((root (expand-file-name
                               (locate-dominating-file
                                default-directory ".dir-locals.el")))
                        (dub (lambda (dir target)
                               (format "(cd %s && dub build %s --compiler=ldc2 --build=debug)"
                                       (shell-quote-argument (concat root dir))
                                       target))))
                   (setq-local compile-command
                               (mapconcat #'identity
                                          (list (funcall dub "" "")
                                                (funcall dub "" ":guidemo")
                                                (funcall dub "yguilib" ":helloworld"))
                                          " && ")))))))
