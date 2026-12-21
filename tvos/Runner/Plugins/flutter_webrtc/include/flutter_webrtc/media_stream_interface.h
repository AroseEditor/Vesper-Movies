/*
 *  Copyright 2012 The WebRTC project authors. All Rights Reserved.
 *
 *  Use of this source code is governed by a BSD-style license
 *  that can be found in the LICENSE file in the root of the source
 *  tree. An additional intellectual property rights grant can be found
 *  in the file PATENTS.  All contributing project authors may
 *  be found in the AUTHORS file in the root of the source tree.
 */


#ifdef __cplusplus
#ifndef API_MEDIA_STREAM_INTERFACE_H_
#define API_MEDIA_STREAM_INTERFACE_H_

#include <stddef.h>
#include <string>
#include <vector>
#include <memory>
#include <utility>

namespace webrtc {

    class ObserverInterface {
    public:
        virtual void OnChanged() = 0;
    protected:
        virtual ~ObserverInterface() {}
    };
    class NotifierInterface {
    public:
        virtual void RegisterObserver(ObserverInterface* observer) = 0;
        virtual void UnregisterObserver(ObserverInterface* observer) = 0;
        virtual ~NotifierInterface() {}
    };
    
    enum class RefCountReleaseStatus { kDroppedLastRef, kOtherRefsRemained };
    class RefCountInterface {
    public:
        virtual void AddRef() const = 0;
        virtual RefCountReleaseStatus Release() const = 0;
    protected:
        virtual ~RefCountInterface() {}
    };

    class MediaSourceInterface : public RefCountInterface,
                                 public NotifierInterface {
    public:
        enum SourceState { kInitializing, kLive, kEnded, kMuted };
        virtual SourceState state() const = 0;
        virtual bool remote() const = 0;
    protected:
        ~MediaSourceInterface() override = default;
    };

    class AudioTrackSinkInterface {
    public:
        virtual void OnData(const void* audio_data,
                            int bits_per_sample,
                            int sample_rate,
                            size_t number_of_channels,
                            size_t number_of_frames) {
            
        };
        virtual void OnData(const void* audio_data,
                            int bits_per_sample,
                            int sample_rate,
                            size_t number_of_channels,
                            size_t number_of_frames,
                            void* absolute_capture_timestamp_ms) {
          return OnData(audio_data, bits_per_sample, sample_rate, number_of_channels,
                        number_of_frames);
        }
        virtual int NumPreferredChannels() const { return -1; }
    protected:
        virtual ~AudioTrackSinkInterface() {}
    };
    class AudioSourceInterface : public MediaSourceInterface {
    public:
        class AudioObserver {
        public:
            virtual void OnSetVolume(double volume) = 0;
        protected:
            virtual ~AudioObserver() {}
        };
        virtual void SetVolume(double volume) {}
        virtual void RegisterAudioObserver(AudioObserver* observer) {}
        virtual void UnregisterAudioObserver(AudioObserver* observer) {}
        virtual void AddSink(AudioTrackSinkInterface* sink) {}
        virtual void RemoveSink(AudioTrackSinkInterface* sink) {}
    };
}
namespace rtc {
    
    template <class T>
    class scoped_refptr {
     public:
      typedef T element_type;
      scoped_refptr() : ptr_(nullptr) {}
      scoped_refptr(std::nullptr_t) : ptr_(nullptr) {}
      explicit scoped_refptr(T* p) : ptr_(p) {
        if (ptr_)
          ptr_->AddRef();
      }
      scoped_refptr(const scoped_refptr<T>& r) : ptr_(r.ptr_) {
        if (ptr_)
          ptr_->AddRef();
      }
      template <typename U>
      scoped_refptr(const scoped_refptr<U>& r) : ptr_(r.get()) {
        if (ptr_)
          ptr_->AddRef();
      }
      scoped_refptr(scoped_refptr<T>&& r) noexcept : ptr_(r.release()) {}
      template <typename U>
      scoped_refptr(scoped_refptr<U>&& r) noexcept : ptr_(r.release()) {}
      ~scoped_refptr() {
        if (ptr_)
          ptr_->Release();
      }
      T* get() const { return ptr_; }
      explicit operator bool() const { return ptr_ != nullptr; }
      T& operator*() const { return *ptr_; }
      T* operator->() const { return ptr_; }
      T* release() {
        T* retVal = ptr_;
        ptr_ = nullptr;
        return retVal;
      }
      scoped_refptr<T>& operator=(T* p) {
        if (p)
          p->AddRef();
        if (ptr_)
          ptr_->Release();
        ptr_ = p;
        return *this;
      }
      scoped_refptr<T>& operator=(const scoped_refptr<T>& r) {
        return *this = r.ptr_;
      }
      template <typename U>
      scoped_refptr<T>& operator=(const scoped_refptr<U>& r) {
        return *this = r.get();
      }
      scoped_refptr<T>& operator=(scoped_refptr<T>&& r) noexcept {
        scoped_refptr<T>(std::move(r)).swap(*this);
        return *this;
      }
      template <typename U>
      scoped_refptr<T>& operator=(scoped_refptr<U>&& r) noexcept {
        scoped_refptr<T>(std::move(r)).swap(*this);
        return *this;
      }
      void swap(T** pp) noexcept {
        T* p = ptr_;
        ptr_ = *pp;
        *pp = p;
      }
      void swap(scoped_refptr<T>& r) noexcept { swap(&r.ptr_); }
     protected:
      T* ptr_;
    };
};

#endif
#endif
